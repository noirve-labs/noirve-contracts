// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice LOCAL DEV ONLY. Anyone can mint (faucet). Never deploy this to a public chain.
contract DevToken is ERC20 {
    uint8 private immutable _dec;

    constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
        _dec = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _dec;
    }

    function faucet(address to, uint256 amount) external {
        require(amount <= 1e12 * 10 ** _dec, "DevToken: too much");
        _mint(to, amount);
    }
}

/// @notice LOCAL DEV ONLY wrapped ETH.
contract DevWETH is ERC20 {
    constructor() ERC20("Wrapped Ether (dev)", "WETH") {}

    receive() external payable {
        _mint(msg.sender, msg.value);
    }

    function deposit() external payable {
        _mint(msg.sender, msg.value);
    }

    function withdraw(uint256 amount) external {
        _burn(msg.sender, amount);
        (bool ok,) = msg.sender.call{value: amount}("");
        require(ok, "DevWETH: send failed");
    }
}
