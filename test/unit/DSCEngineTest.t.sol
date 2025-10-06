// SPDX-License-Identifier:MIT-

pragma solidity ^0.8.30;

import{Test} from "forge-std/Test.sol";
import {DeployDsc} from "../../script/DeployDsc.s.sol";
import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {ERC20Mock} from "lib/openzepplin-contracts/contracts/mocks/ERC20Mock.sol";

contract DSCEngineTest is Test{

    DeployDsc deployer;
    DecentralizedStableCoin dsc;
    DSCEngine dsce;
    HelperConfig config;
    address ethUsdPriceFeed;
    address weth;
    address btcUsdPriceFeed;

    address user = makeAddr("user");
    uint256 public constant AMOUNT_COLLATERAL = 10 ether;
    uint256 public user_Balance = 10 ether;

    function setUp() public{
        deployer = new DeployDsc();
        (dsc, dsce, config) = deployer.run();
        (ethUsdPriceFeed, btcUsdPriceFeed, weth, ,) = config.activeNetworkConfig();
        vm.deal(user, user_Balance);

        ERC20Mock(weth).mint(user, 10 ether);
    }

    /////////////////////////
    ///Constructor test ////
    ///////////////////////
    address[] public tokenAddresses;
    address[] public priceFeedAddresses;

    function testRevertIfTokenLengthDosentMatchPriceFeed() public{
        tokenAddresses.push(weth);
        priceFeedAddresses.push(ethUsdPriceFeed);
        priceFeedAddresses.push(btcUsdPriceFeed);
        vm.expectRevert(
        DSCEngine.DSCEngine__tokenAddressesAndPriceFeedAddressesMustBeEqual.selector);
        new DSCEngine(tokenAddresses, priceFeedAddresses, address(dsc));
    }

    //////////////////
    ///Price test ////
    //////////////////

    function testgetTokenAmountFromUsd() public{
        uint256 usdAmount = 100 ether;
        uint256 expectedWeth = 0.05 ether;
        uint256 actuallWeth = dsce.getTokenAmountFromUsd(weth, usdAmount);
        assertEq(actuallWeth, expectedWeth);
    }

    function testGetUsdValue() public{
        uint256 ethAmount = 15e18;
        // 15e18 * 2000/ETH = 30000e18;
        uint256 expectedPrice = 30000e18;
        uint256 acctuallUsd = dsce.getUsdValue(weth, ethAmount);
        assertEq(acctuallUsd, expectedPrice);
    }

    function testGetTokenAmountFromUsd() public{
        uint256 usdAmount = 100 ether;
        uint256 expectedWeth = 0.05 ether;
        uint256 acctualWeth = dsce.getTokenAmountFromUsd(weth, usdAmount);
        assertEq(expectedWeth, acctualWeth);
    }

    ///////////////////////////////
    ///DepositeCollateral test ////
    //////////////////////////////

    function testRevertsIfCollateralZero() public{
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dsce),  AMOUNT_COLLATERAL);
        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        dsce.depositeCollateral(weth, 0);
        vm.stopPrank();
    }

    function testRevertIfUnapprovedCollateral() public{
        ERC20Mock ranToken = new ERC20Mock("RAN", "RAN", user, 10 ether);
        vm.startPrank(user);
        vm.expectRevert(DSCEngine.DSCEngine_NotAllowedToken.selector);
        dsce.depositeCollateral(address(ranToken), 10 ether);
        vm.stopPrank();
    }

    modifier depositeCollateral(){
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dsce), 10 ether);
        dsce.depositeCollateral(weth, 10 ether);
        vm.stopPrank();
        _;
    }

    function testCanDepositeCollateralAndGetAccountInfo() public depositeCollateral{
        (uint256 totalDscMinted, uint256 collateralValueInUsd) = dsce._getAccountInformation(user);
        uint256 expectedDscMinted = 0;
        uint256 expectedDepositeAmount = dsce.getTokenAmountFromUsd(weth, collateralValueInUsd);
        assertEq(totalDscMinted, expectedDscMinted);
        assertEq(expectedDepositeAmount, 10 ether);
    }

    ///////////////////////////////
    ///liquidation test ////
    //////////////////////////////

    modifier deposideCollateralAndMintDsc(){
        vm.startPrank(msg.sender);
        ERC20Mock(weth).approve(address(dsce), 10 ether);
        dsce.depositeCollateralAndMintDsc(weth, 10 ether, 1 ether);
        _;
    }

    function testCanLiquidateUser() public deposideCollateralAndMintDsc{

    }

}   