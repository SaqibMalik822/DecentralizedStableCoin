// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;
/*
 * @title  DecentralizedStableCoin
 * @author SaqibMalik
 * @notice colloteral --> ETH & BTC
 * @Minting --> Algrothemic
 * @Relative Stability --> Pegged to $$
 * 
 * This contract is going to be an ERC20 implementation of our stablecoin system
 * 
 * This contract is ment to be goverened by DSCEngine
 * 
 */

import {ERC20Burnable, ERC20} from "../lib/openzepplin-contracts/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import {Ownable} from "../lib/openzepplin-contracts/contracts/access/Ownable.sol";

contract DecentralizedStableCoin is ERC20Burnable, Ownable {
    
    error DecentralizedStableCoin_MustBeMoreThanZero();
    error DecentralizedStableCoin_BurnAmmountExeedsBalance();
    error DecentralizedStableCoin_NotZeroAddress();

    constructor() ERC20("DogeshBhai", "MODI") {}

    function burn(uint256 _amount) public override onlyOwner {
        uint256 balance = balanceOf(msg.sender);
        if (_amount <= 0) {
            revert DecentralizedStableCoin_MustBeMoreThanZero();
        }
        if (balance < _amount) {
            revert DecentralizedStableCoin_BurnAmmountExeedsBalance();
        }
        super.burn(_amount);
    }

    function mint(address to, uint256 amount) external onlyOwner returns (bool) {
        if (to == address(0)) {
            revert DecentralizedStableCoin_NotZeroAddress();
        }
        if (amount <= 0) {
            revert DecentralizedStableCoin_MustBeMoreThanZero();
        }
        _mint(to, amount);
        return true;
    }
}
