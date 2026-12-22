// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import {NoirToken} from "src/noirve/NoirToken.sol";

/**
 * Deploys the $NOIR token. Run ONLY when you have decided to launch it. Never reads a private key:
 *   forge script script/deploy-noir-token.s.sol --rpc-url robinhood_testnet --account noirve-deployer --sender <you> --broadcast
 * Env:
 *   NOIR_RECIPIENT     address that receives the whole supply (default: the deployer)
 *   NOIR_SUPPLY_WHOLE  total supply in whole tokens            (default: 1,000,000,000)
 */
contract NoirTokenDeployer is Script {
    function run() external returns (NoirToken token) {
        address recipient = vm.envOr("NOIR_RECIPIENT", msg.sender);
        uint256 supply = vm.envOr("NOIR_SUPPLY_WHOLE", uint256(1_000_000_000)) * 1e18;
        vm.startBroadcast(msg.sender);
        token = new NoirToken(recipient, supply);
        vm.stopBroadcast();
        console.log("NOIR token:", address(token));
        console.log("Supply sent to:", recipient);
    }
}
