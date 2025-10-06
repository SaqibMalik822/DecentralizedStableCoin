// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {DecentralizedStableCoin} from "./DecentralizedStableCoin.sol";
import {ReentrancyGuard} from "lib/openzepplin-contracts/contracts/security/ReentrancyGuard.sol";
import {IERC20} from "lib/openzepplin-contracts/contracts/token/ERC20/IERC20.sol";
import {AggregatorV3Interface} from "chainlink-contracts/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";


/** 
 * @title DSCEngine
 * @author Saqib Malik
 * @notice This contract is designed to be as minimal as possible,
 *  and have mantain 1 token == 1$ peg.
 * 
 * This StableCoin has the properties
 * --Exogenous Collateral
 * --Dollar Pegged
 * --Algorithemic Minting
 * 
 * and redeeming, as well as depositing and withdrawing collateral.
 * @notice This contract is the core of the dsc system. It handels all the logic for mining
 */


contract DSCEngine is ReentrancyGuard{
    ///////////////////
    //// errors      //
    ///////////////////

    error DSCEngine__NeedsMoreThanZero();
    error DSCEngine__tokenAddressesAndPriceFeedAddressesMustBeEqual();
    error DSCEngine_NotAllowedToken();
    error DSCEngine_transferFailed();
    error DSCEngine__BreaksHealthFactor(uint256 healthFactor);
    error DSCEngine__mintFailed();
    error DSCEngine__healthFactorOk();
    error DSCEngine_HealthFactorNotImproved();


    ///////////////////
    //// state variables     //
    ///////////////////
    
    uint256 private constant LIQUADITATION_THRESHOLD = 50;
    uint256 private constant LIQUIDATION_BONUS = 10; // This means a 10% bonus.

    mapping(address token => address priceFeed) private s_priceFeed;
    mapping(address user => mapping(address token => uint256 amount)) private s_collateralDeposited;
    mapping(address user => uint256 amountDscMinted) private s_dscMinted;

    address[] private s_collateralTokens;

    DecentralizedStableCoin private immutable i_dsc;


    ///////////////////
    //// events      //
    ///////////////////

    event collateralDeposited(address indexed user, address token, uint256 indexed amount);
    event collateralRedemmed(address indexed redeemedFrom, address to, address token, uint256 amount);
    ///////////////////

    //// Modifiers   //
    ///////////////////

    modifier moreThanZero(uint256 amount){
        if(amount == 0){
            revert  DSCEngine__NeedsMoreThanZero();
        }
        _;
    }

    modifier isAllowedToken(address token){
        if(s_priceFeed[token] == address(0)){
            revert DSCEngine_NotAllowedToken(); 
        }
        _;
    }

    ///////////////////
    //// functions   //
    ///////////////////

    constructor(
        address[] memory tokenAddresses, 
        address[] memory priceFeedAddresses,
        address dscAddress){
            // USD Price Feed
            if(tokenAddresses.length != priceFeedAddresses.length){
                revert DSCEngine__tokenAddressesAndPriceFeedAddressesMustBeEqual();
            }
            for(uint256 i = 0; i < tokenAddresses.length; i++){
                s_priceFeed[tokenAddresses[i]] = priceFeedAddresses[i];
                s_collateralTokens.push(tokenAddresses[i]);
            }
            i_dsc = DecentralizedStableCoin(dscAddress);
    }


    ////////////////////////////////
    ////// external functions   ///
    //////////////////////////////


    function depositeCollateralAndMintDsc(address tokenCollateralAddress,
    uint256 amountCollateral,
    uint256 amountDscToMint) external {
        depositeCollateral(tokenCollateralAddress, amountCollateral);
        mintDsc(amountDscToMint);
    }


    /**
     * @param tokenCollateralAddress The address of the token to deposite as collateral
     * @param amountCollateral The amount of collateral to deposite
     */

    function depositeCollateral(
        address tokenCollateralAddress,
        uint256 amountCollateral
    ) public moreThanZero(amountCollateral) 
      isAllowedToken(tokenCollateralAddress)
      nonReentrant
    {
        s_collateralDeposited[msg.sender][tokenCollateralAddress] += amountCollateral;
        emit collateralDeposited(msg.sender, tokenCollateralAddress ,amountCollateral);
        bool success = IERC20(tokenCollateralAddress).transferFrom(msg.sender, address(this), amountCollateral);
        if(!success){
            revert DSCEngine_transferFailed();
        }
    }

    // in order to redeem collateral.
    // health must be greater than 1 after collateral pulled.
    // CEI --> checks, effects, interaction.

    function redeemCollateralForDsc(address tokenCollateralAddress, uint256 amountCollateral, uint256 amountDscToBurn) 
        external 
        moreThanZero(amountCollateral)
        nonReentrant
    {

        burnDsc(amountDscToBurn);
        redeemCollateral(tokenCollateralAddress, amountCollateral);
    }

    function redeemCollateral(address tokenCollateralAddress, uint256 amountCollateral) public moreThanZero(amountCollateral) {
        _redeemCollateral(msg.sender, msg.sender, tokenCollateralAddress, amountCollateral);
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    /**
     * @notice follows CEI
     * @param dscAmountToMint the ammount of Decentralized StableCoin To Mint.
     * @notice they must have more collateral than minimum threshold
     */

    function mintDsc(uint256 dscAmountToMint) public moreThanZero(dscAmountToMint) nonReentrant {
        s_dscMinted[msg.sender] += dscAmountToMint;
        _revertIfHealthFactorIsBroken(msg.sender);
        bool mint = i_dsc.mint(msg.sender, dscAmountToMint);
        if(!mint){
            revert DSCEngine__mintFailed();
        }
    }


    function burnDsc(uint256 amount) public moreThanZero(amount) {
        _burnDsc(amount, msg.sender, msg.sender);
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    // if we do start nearing underCollateralized, we need someone to liquidate positions.

    // $100 eth, $50 token.
    // $20 eth, $50 token

    /*
    * @param collateral the erc20 collateral address to liquidate from user.
    * @param user The user who has broken the health factor, their helthfactor should be bellow 1.
    * @param debtToCover the amount of DSCyou want to burn to improve users healthFactor.
     */

    function liquidate(address collateral, address user, uint256 debtToCover) external moreThanZero(debtToCover)nonReentrant{
        // need to chect helathFactor of the user
        uint256 startingUserHealthFactor = _healthFactor(user);
        if(startingUserHealthFactor >= 1e18){
            revert DSCEngine__healthFactorOk();
        }
        // we want to burn their DSC debt
        // and take their collateral
        uint256 tokenAmountFromDebtCovered = getTokenAmountFromUsd(collateral, debtToCover);
        // And give them a 10% bonus.
        // we are giving liquidator $110 of weth for 100 DSC.
        uint256 bonusCollateral = (tokenAmountFromDebtCovered * LIQUIDATION_BONUS) / 100;
        uint256 totalCollateralToRedeem = tokenAmountFromDebtCovered + bonusCollateral;

        _redeemCollateral(user, msg.sender, collateral, totalCollateralToRedeem);
        _burnDsc(debtToCover, user, msg.sender);

        uint256 endingUserHealthFactor = _healthFactor(user);

        if(endingUserHealthFactor <= startingUserHealthFactor){
            revert DSCEngine_HealthFactorNotImproved();
        }
        _revertIfHealthFactorIsBroken(msg.sender);

    }
 
    function getHealthFactor() external view {}


    /////////////////////////////////////////
    ///private & internal view functions ///
    ///////////////////////////////////////

    /*
     * @dev low level internal function. Do nit call unless function calling it is checking for healthFactor being broken
     */

    function _burnDsc(uint256 amountDscToBurn, address burnOnBehalfOf, address dscFrom) private {
        s_dscMinted[burnOnBehalfOf] -= amountDscToBurn;
        bool success = i_dsc.transferFrom(dscFrom, address(this), amountDscToBurn);
        if(!success){
            revert DSCEngine_transferFailed();
        }
        i_dsc.burn(amountDscToBurn);
    }

    function _redeemCollateral(address from, address to, address tokenCollateralAddress, uint256 amountCollateral) private{
        s_collateralDeposited[from][tokenCollateralAddress] -= amountCollateral;
        emit collateralRedemmed(from, to, tokenCollateralAddress, amountCollateral);
        bool success = IERC20(tokenCollateralAddress).transfer(msg.sender, amountCollateral);
        if(!success){
            revert DSCEngine_transferFailed();
        }
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    function _getAccountInformation(address user) public view returns(uint256 totalDscMinted,
     uint256 collateralValueInUsd){
        totalDscMinted = s_dscMinted[user];
        collateralValueInUsd = getAccountCollateralValue(user);
    }

    /**
     * @param user returns how close the user is to liquidation.
     * if the user goes bellow 1 they can get liquidated.
     */
    function _healthFactor(address user) internal view returns(uint256){
        (uint256 totalDscMinted, uint256 collateralValueInUsd ) = _getAccountInformation(user);
        uint256 collateralAdjustedInThreshold = (collateralValueInUsd * LIQUADITATION_THRESHOLD) / 100;
        return(collateralAdjustedInThreshold * 1e18) / totalDscMinted;
        // return (totalDscMinted/collateralValueInUsd);
    }

    function _revertIfHealthFactorIsBroken(address user) internal view {
        uint256 usersHealthFactor = _healthFactor(user);
        if(usersHealthFactor < 1){
            revert DSCEngine__BreaksHealthFactor(usersHealthFactor);
        }
    }

    
    /////////////////////////////////////
    ///public & External view functions ///
    ///////////////////////////////////

    function getAccountCollateralValue(address user) public view returns(uint256 totalCollateralValueInUsd){
        for(uint256 i=0; i < s_collateralTokens.length; i++){
            address token = s_collateralTokens[i];
            uint256 amount = s_collateralDeposited[user][token];
            totalCollateralValueInUsd += getUsdValue(token, amount);
        }
        return totalCollateralValueInUsd;
    }

    function getUsdValue(address token, uint256 amount) public view returns(uint256){
        AggregatorV3Interface priceFeed = AggregatorV3Interface(s_priceFeed[token]);
        (,int256 price,,,) = priceFeed.latestRoundData();
        // 1 ETH = 1000
        // The returned value from cl will be 1000 * 1e8

        return ((uint256(price) * 1e10) * amount) / 1e18;
    }

    function getTokenAmountFromUsd(address token, uint256 UsdamountInWei) public view returns(uint256){
        // price of eth (token)
        AggregatorV3Interface priceFeed = AggregatorV3Interface(s_priceFeed[token]);
        (, int price,,,) = priceFeed.latestRoundData();
        return (UsdamountInWei * 1e18) / (uint256(price) * 1e10);

    }
}