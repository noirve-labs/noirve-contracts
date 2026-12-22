// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {ERC20Burnable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";

/**
 * @title NOIRVE ($NOIR)
 * @notice Plain fixed-supply ERC20. The whole supply is minted once, to `recipient`, at deployment.
 * No owner, no admin, no further minting, no transfer tax, no blacklist, no pause, no upgrade.
 * Holders can burn their own tokens. Supports EIP-2612 permit (gasless approvals).
 */
contract NoirToken is ERC20, ERC20Permit, ERC20Burnable {
    constructor(address recipient, uint256 totalSupply_) ERC20("NOIRVE", "NOIR") ERC20Permit("NOIRVE") {
        require(recipient != address(0), "NoirToken: zero recipient");
        require(totalSupply_ > 0, "NoirToken: zero supply");
        _mint(recipient, totalSupply_);
    }
}
