// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {TestnetSeed} from "./TestnetSeed.s.sol";
import {TestnetToken} from "./TestnetToken.sol";
import {ILBFactory} from "src/interfaces/ILBFactory.sol";
import {ILBPair} from "src/interfaces/ILBPair.sol";
import {ILBRouter} from "src/interfaces/ILBRouter.sol";
import {LBFactory} from "src/LBFactory.sol";
import {LBRouter} from "src/LBRouter.sol";
import {NoirStockVault} from "src/noirve/NoirStockVault.sol";
import {NoirvePresets} from "src/noirve/NoirvePresets.sol";
import {NoirveVault} from "src/noirve/NoirveVault.sol";

/**
 * ROBINHOOD CHAIN TESTNET ONLY. Adds the $NOIR / stock loop to the deployment in deployments/testnet.json:
 * a stock vault, a new NoirveVault that routes to it, a test $NOIR token with no value, a tNOIR/tNVDA pool
 * with a 25% protocol share, a few test trades, and the first collect. You must own the factory.
 * Never reads a private key.
 */
contract TestnetStockVault is TestnetSeed {
    uint16 constant STEP = 125;

    function run() external override returns (Deployed memory) {
        require(block.chainid == 46630, "Robinhood Chain testnet (46630) only");
        sender = msg.sender;
        string memory j = vm.readFile("deployments/testnet.json");
        dep.factory = LBFactory(vm.parseJsonAddress(j, ".contracts.factory"));
        dep.router = LBRouter(payable(vm.parseJsonAddress(j, ".contracts.router")));
        address nvda = vm.parseJsonAddress(j, ".tokens[2].address");
        address usd = vm.parseJsonAddress(j, ".tokens[1].address");
        require(dep.factory.owner() == sender, "you do not own the factory");
        uint256 n = dep.factory.getNumberOfLBPairs();

        vm.startBroadcast(sender);
        NoirStockVault stocks = new NoirStockVault(sender);
        NoirveVault vault = new NoirveVault(ILBFactory(address(dep.factory)), sender, sender);
        dep.factory.setFeeRecipient(address(vault));
        for (uint256 i; i < n; ++i) {
            vault.startHistory(dep.factory.getLBPairAtIndex(i));
        }

        TestnetToken noir = new TestnetToken("Test NOIR (NOIRVE test, no value)", "tNOIR", 18, 10_000_000);
        toks.push(Tok("tNOIR", "Test NOIR", 10_000, address(noir), 18)); // sample price $0.01, only to open the pool
        toks.push(Tok("tNVDA", "Test NVIDIA", 180e6, nvda, 18));
        dep.factory.addQuoteAsset(IERC20(nvda));
        pools.push(Pool(0, 1, STEP, 50_000));
        _seed(0);

        NoirvePresets.Preset memory p = NoirvePresets.get(STEP);
        dep.factory.setFeesParametersOnPair(
            IERC20(address(noir)), IERC20(nvda), STEP, p.baseFactor, p.filterPeriod, p.decayPeriod,
            p.reductionFactor, p.variableFeeControl, 2_500, p.maxVolatilityAccumulator
        );
        ILBPair pair = dep.factory.getLBPairInformation(IERC20(address(noir)), IERC20(nvda), STEP).LBPair;
        vault.setNoir(IERC20(address(noir)), address(stocks));
        vault.addNoirPair(pair);

        // test trades, so the loop has something to work with
        TestnetToken(nvda).faucet(sender, 100e18);
        TestnetToken(usd).faucet(sender, 10_000e6);
        IERC20(nvda).approve(address(dep.router), type(uint256).max);
        IERC20(usd).approve(address(dep.router), type(uint256).max);
        _swap(nvda, address(noir), STEP, 10e18);
        _swap(address(noir), nvda, STEP, 100_000e18);
        _swap(usd, nvda, 20, 4_000e6);
        _swap(nvda, usd, 20, 20e18);
        vault.collect(pair);
        vm.stopBroadcast();

        require(IERC20(nvda).balanceOf(address(stocks)) > 0, "nothing reached the stock vault");
        require(noir.balanceOf(vault.BURN()) > 0, "nothing was burned");
        vm.writeFile(
            "deployments/testnet-stockvault.txt",
            string.concat(
                vm.toString(address(vault)), " ", vm.toString(address(stocks)), " ",
                vm.toString(address(noir)), " ", vm.toString(address(pair))
            )
        );
        console.log("NoirveVault   ", address(vault));
        console.log("NoirStockVault", address(stocks));
        console.log("tNOIR         ", address(noir));
        console.log("stock held    ", IERC20(nvda).balanceOf(address(stocks)));
        console.log("tNOIR burned  ", noir.balanceOf(vault.BURN()));
        return dep;
    }

    function _swap(address from, address to, uint256 step, uint256 amount) internal {
        ILBRouter.Path memory path;
        path.pairBinSteps = new uint256[](1);
        path.pairBinSteps[0] = step;
        path.versions = new ILBRouter.Version[](1);
        path.versions[0] = ILBRouter.Version.V2_1;
        path.tokenPath = new IERC20[](2);
        path.tokenPath[0] = IERC20(from);
        path.tokenPath[1] = IERC20(to);
        dep.router.swapExactTokensForTokens(amount, 0, path, sender, block.timestamp + 1800);
    }
}

/// Second step, at least 10 minutes later: put the tNVDA/tUSD fees back into that pool.
contract TestnetCompound is TestnetSeed {
    function run() external override returns (Deployed memory) {
        require(block.chainid == 46630, "Robinhood Chain testnet (46630) only");
        string memory j = vm.readFile("deployments/testnet.json");
        LBFactory factory = LBFactory(vm.parseJsonAddress(j, ".contracts.factory"));
        NoirveVault vault = NoirveVault(factory.getFeeRecipient());
        ILBPair pair = factory.getLBPairInformation(
            IERC20(vm.parseJsonAddress(j, ".tokens[2].address")),
            IERC20(vm.parseJsonAddress(j, ".tokens[1].address")),
            20
        ).LBPair;
        uint24 id = pair.getActiveId();
        vm.startBroadcast(msg.sender);
        vault.compound(pair, 5, id, 3, type(uint256).max, type(uint256).max);
        vm.stopBroadcast();
        console.log("compounded around bin", id);
        return dep;
    }
}
