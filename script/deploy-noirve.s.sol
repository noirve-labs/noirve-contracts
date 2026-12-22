// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Script.sol";

import {LBFactory} from "src/LBFactory.sol";
import {ILBRouter, IJoeFactory, ILBLegacyFactory, ILBLegacyRouter, IWNATIVE, LBRouter} from "src/LBRouter.sol";
import {IERC20, LBPair} from "src/LBPair.sol";
import {LBQuoter} from "src/LBQuoter.sol";
import {LBLens} from "src/noirve/LBLens.sol";
import {NoirvePresets} from "src/noirve/NoirvePresets.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";

/**
 * NOIRVE deploy script. It never reads a private key.
 * You sign with your own wallet, for example an encrypted Foundry keystore:
 *
 *   cast wallet import noirve-deployer --interactive     (once; you type the key yourself)
 *   forge script script/deploy-noirve.s.sol --rpc-url robinhood_testnet --account noirve-deployer --sender <your address> --broadcast
 *
 * Settings come from environment variables:
 *   NOIRVE_WNATIVE        wrapped native token (WETH) address on the target chain   (required)
 *   NOIRVE_QUOTE_ASSETS   comma-separated quote tokens, e.g. USDG,WETH               (required)
 *   NOIRVE_FEE_RECIPIENT  address receiving the 5% protocol share                    (default: deployer)
 *   NOIRVE_OWNER          final factory owner, ideally a multisig                    (default: deployer)
 *   NOIRVE_NETWORK        file name for the app config: testnet or mainnet          (default: testnet)
 *   NOIRVE_PUBLIC_RPC     public RPC URL the app should read from                   (optional)
 *   NOIRVE_EXPLORER       block explorer URL                                         (optional)
 * After a --broadcast run the app config is written to deployments/<NOIRVE_NETWORK>.json:
 * copy it to WEBSITE/deploy/ and open app.html?chain=testnet.
 */
contract NoirveDeployer is Script {
    uint256 internal constant FLASHLOAN_FEE = 5e12; // 0.0005%

    struct Deployed {
        LBFactory factory;
        LBPair pairImplementation;
        LBRouter router;
        LBQuoter quoter;
        LBLens lens;
    }

    function run() external virtual returns (Deployed memory d) {
        address deployer = msg.sender;
        address wnative = vm.envAddress("NOIRVE_WNATIVE");
        address[] memory quoteAssets = vm.envAddress("NOIRVE_QUOTE_ASSETS", ",");
        address feeRecipient = vm.envOr("NOIRVE_FEE_RECIPIENT", deployer);
        address owner = vm.envOr("NOIRVE_OWNER", deployer);

        console.log("Chain id:", block.chainid);
        console.log("Deployer:", deployer);

        vm.startBroadcast(deployer);
        d = deploy(deployer, feeRecipient, owner, wnative, quoteAssets);
        vm.stopBroadcast();

        console.log("LBFactory           ", address(d.factory));
        console.log("LBPair implementation", address(d.pairImplementation));
        console.log("LBRouter            ", address(d.router));
        console.log("LBQuoter            ", address(d.quoter));
        console.log("LBLens              ", address(d.lens));
        if (owner != deployer) console.log("Ownership offered to", owner, "- it must call acceptOwnership()");

        _writeAppConfig(d, quoteAssets);
    }

    function _writeAppConfig(Deployed memory d, address[] memory quoteAssets) internal {
        string memory network = vm.envOr("NOIRVE_NETWORK", string("testnet"));
        string memory j = string.concat(
            '{"chainId":', vm.toString(block.chainid),
            ',"startBlock":', vm.toString(block.number),
            ',"chainName":"Robinhood Chain ', network,
            '","rpc":"', vm.envOr("NOIRVE_PUBLIC_RPC", string("")),
            '","explorer":"', vm.envOr("NOIRVE_EXPLORER", string("")),
            '","contracts":{"factory":"', vm.toString(address(d.factory)),
            '","router":"', vm.toString(address(d.router)),
            '","quoter":"', vm.toString(address(d.quoter)),
            '","lens":"', vm.toString(address(d.lens)),
            '"},"tokens":['
        );
        for (uint256 i; i < quoteAssets.length; ++i) {
            IERC20Metadata t = IERC20Metadata(quoteAssets[i]);
            string memory sym = t.symbol();
            if (quoteAssets[i] == vm.envAddress("NOIRVE_WNATIVE")) sym = "ETH"; // app shows WETH pools as ETH
            j = string.concat(
                j, i == 0 ? "" : ",",
                '{"symbol":"', sym,
                '","name":"', t.name(),
                '","address":"', vm.toString(quoteAssets[i]),
                '","decimals":', vm.toString(uint256(t.decimals())),
                ',"usd":0}'
            );
        }
        string memory path = string.concat("deployments/", network, ".json");
        vm.writeFile(path, string.concat(j, "]}"));
        console.log("App config written to", path);
    }

    function deploy(
        address deployer,
        address feeRecipient,
        address owner,
        address wnative,
        address[] memory quoteAssets
    ) public returns (Deployed memory d) {
        d.factory = new LBFactory(feeRecipient, deployer, FLASHLOAN_FEE);
        d.pairImplementation = new LBPair(d.factory);
        d.factory.setLBPairImplementation(address(d.pairImplementation));

        // No legacy Joe V1 / LB V2.0 deployments exist on a new chain: pass zero addresses.
        d.router = new LBRouter(
            d.factory,
            IJoeFactory(address(0)),
            ILBLegacyFactory(address(0)),
            ILBLegacyRouter(address(0)),
            IWNATIVE(wnative)
        );
        d.quoter = new LBQuoter(address(0), address(0), address(d.factory), address(0), address(d.router));
        d.lens = new LBLens(d.factory);

        for (uint256 i; i < quoteAssets.length; ++i) {
            d.factory.addQuoteAsset(IERC20(quoteAssets[i]));
        }

        uint16[12] memory steps = NoirvePresets.binSteps();
        for (uint256 i; i < steps.length; ++i) {
            NoirvePresets.Preset memory p = NoirvePresets.get(steps[i]);
            d.factory.setPreset(
                p.binStep,
                p.baseFactor,
                p.filterPeriod,
                p.decayPeriod,
                p.reductionFactor,
                p.variableFeeControl,
                p.protocolShare,
                p.maxVolatilityAccumulator,
                p.isOpen
            );
        }

        if (owner != deployer) d.factory.transferOwnership(owner);
    }
}
