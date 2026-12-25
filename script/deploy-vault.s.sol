// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Script.sol";

import {NoirveVault} from "src/noirve/NoirveVault.sol";
import {ILBFactory} from "src/interfaces/ILBFactory.sol";

/**
 * Deploys NoirveVault and, if you own the factory, points the protocol fees at it.
 * It never reads a private key; you sign with your own encrypted keystore:
 *
 *   forge script script/deploy-vault.s.sol --rpc-url robinhood_testnet --account noirve-deployer --sender <your address> --broadcast
 *
 *   NOIRVE_FACTORY  LBFactory address                      (required)
 *   NOIRVE_OWNER    vault owner, ideally a multisig        (default: deployer)
 *   NOIRVE_KEEPER   address allowed to compound and pull   (default: deployer)
 */
contract DeployVault is Script {
    function run() external returns (NoirveVault vault) {
        require(block.chainid != 4663, "mainnet: not before an audit");
        address deployer = msg.sender;
        ILBFactory factory = ILBFactory(vm.envAddress("NOIRVE_FACTORY"));

        vm.startBroadcast(deployer);
        vault = new NoirveVault(
            factory, vm.envOr("NOIRVE_OWNER", deployer), vm.envOr("NOIRVE_KEEPER", deployer)
        );
        factory.setFeeRecipient(address(vault)); // reverts unless the deployer owns the factory
        vm.stopBroadcast();

        console.log("NoirveVault", address(vault));
    }
}
