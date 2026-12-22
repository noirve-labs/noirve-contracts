// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/**
 * @notice TESTNET ONLY. A token with no value that anyone can mint from its faucet, so people
 * can try NOIRVE pools on Robinhood Chain testnet, where the real USDG and stock tokens do not exist.
 * The symbol always starts with "t" and the name says "NOIRVE test, no value".
 * The constructor refuses Robinhood Chain mainnet (4663) and Ethereum mainnet (1).
 */
contract TestnetToken is ERC20 {
    uint8 private immutable _dec;
    uint256 public immutable maxPerCall;

    constructor(string memory name_, string memory symbol_, uint8 decimals_, uint256 maxPerCallWhole)
        ERC20(name_, symbol_)
    {
        require(block.chainid != 4663 && block.chainid != 1, "TestnetToken: testnets only");
        _dec = decimals_;
        maxPerCall = maxPerCallWhole * 10 ** decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _dec;
    }

    /// @notice Mint test tokens to `to`. Free, capped per call. They have no value.
    function faucet(address to, uint256 amount) external {
        require(amount <= maxPerCall, "TestnetToken: over the per-call cap");
        _mint(to, amount);
    }
}
