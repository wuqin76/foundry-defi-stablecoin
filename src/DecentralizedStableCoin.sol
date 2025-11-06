// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20Burnable, ERC20} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract DecentralizedStableCoin is ERC20Burnable, Ownable {
    error DecentralizedStableCoin__BurnZeroCoin();
    error DecentralizedStableCoin__BalanceLessThanAmount();
    error DecentralizedStableCoin__MintToZeroAddress();
    error DecentralizedStableCoin__MintZeroCoin();

    constructor() ERC20("Decentralized Stable Coin", "DSC") Ownable(msg.sender) {}

    function burnDSC(uint256 _amount) external onlyOwner {
        uint256 balance = balanceOf(msg.sender);
        if (_amount == 0) {
            revert DecentralizedStableCoin__BurnZeroCoin();
        }
        if (balance < _amount) {
            revert DecentralizedStableCoin__BalanceLessThanAmount();
        }
        super.burn(_amount);
    }

    function mint(address _to, uint256 _amount) external virtual onlyOwner returns (bool) {
        if (_to == address(0)) {
            revert DecentralizedStableCoin__MintToZeroAddress();
        }
        if (_amount == 0) {
            revert DecentralizedStableCoin__MintZeroCoin();
        }
        _mint(_to, _amount);
        return true;
    }
}
