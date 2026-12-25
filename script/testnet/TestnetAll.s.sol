// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {TestnetSeed} from "./TestnetSeed.s.sol";
import {console} from "forge-std/Script.sol";
import {NoirveVault} from "src/noirve/NoirveVault.sol";
import {ILBFactory} from "src/interfaces/ILBFactory.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * ROBINHOOD CHAIN TESTNET ONLY. Everything {TestnetSeed} does, then NoirveVault: deploy it, make it the
 * fee recipient, and start its price history on every pool. Never reads a private key.
 */
contract TestnetAll is TestnetSeed {
    function run() external override returns (Deployed memory) {
        return _all();
    }

    function _all() internal returns (Deployed memory) {
        _run();
        require(dep.factory.owner() == sender, "TestnetAll: leave NOIRVE_OWNER unset");

        vm.startBroadcast(sender);
        NoirveVault vault = new NoirveVault(ILBFactory(address(dep.factory)), sender, sender);
        dep.factory.setFeeRecipient(address(vault));
        for (uint256 i; i < pools.length; ++i) {
            vault.startHistory(
                dep.factory.getLBPairInformation(
                    IERC20(toks[pools[i].x].addr), IERC20(toks[pools[i].y].addr), pools[i].binStep
                ).LBPair
            );
        }
        vm.stopBroadcast();

        vm.writeFile("deployments/testnet-vault.txt", vm.toString(address(vault)));
        console.log("NoirveVault", address(vault));
        return dep;
    }
}
