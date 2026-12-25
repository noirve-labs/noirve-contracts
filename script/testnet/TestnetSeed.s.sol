// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Script.sol";

import {NoirveDeployer} from "../deploy-noirve.s.sol";
import {ILBRouter} from "src/interfaces/ILBRouter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PriceHelper} from "src/libraries/PriceHelper.sol";
import {TestnetToken} from "./TestnetToken.sol";

/**
 * ROBINHOOD CHAIN TESTNET ONLY (chain id 46630). One command gives a working NOIRVE on testnet:
 *  - deploys NOIRVE (Factory, Router, Quoter, Lens, 12 presets) with the OFFICIAL testnet WETH,
 *  - deploys test tokens: tUSD (6 decimals, stands in for USDG, which has no testnet deployment)
 *    and a few test stock tokens (tNVDA, tTSLA, ...). All have NO value and a public faucet,
 *  - creates tSTOCK/tUSD pools with liquidity, and an ETH/tUSD pool (tUSD side only unless you
 *    set NOIRVE_SEED_ETH),
 *  - writes deployments/testnet.json for app.html?chain=testnet.
 * It never reads a private key. You sign with your own keystore:
 *
 *   forge script script/testnet/TestnetSeed.s.sol --rpc-url robinhood_testnet --account noirve-deployer --sender <you>            (dry run)
 *   forge script script/testnet/TestnetSeed.s.sol --rpc-url robinhood_testnet --account noirve-deployer --sender <you> --broadcast
 *
 * Optional env: NOIRVE_OWNER, NOIRVE_FEE_RECIPIENT (default: you), NOIRVE_SEED_ETH (wei of your
 * testnet ETH to wrap into the ETH/tUSD pool, default 0).
 */
contract TestnetSeed is NoirveDeployer {
    /// Official Robinhood Chain testnet WETH (docs.robinhood.com/chain/protocol-contracts, checked on-chain).
    address constant WETH_TESTNET = 0x7943e237c7F95DA44E0301572D358911207852Fa;
    uint24 constant R = 30; // bins on each side of the active bin

    struct Tok {
        string symbol;
        string name;
        uint256 priceMicro; // sample USD price * 1e6, only to place the opening bin
        address addr;
        uint8 decimals;
    }

    struct Pool {
        uint256 x;
        uint256 y;
        uint16 binStep;
        uint256 usdValue;
    }

    Tok[] toks;
    Pool[] pools;
    Deployed dep;
    address sender;
    uint256 seedEth;

    function run() external virtual override returns (Deployed memory) {
        return _run();
    }

    function _run() internal returns (Deployed memory) {
        require(block.chainid == 46630, "TestnetSeed: Robinhood Chain testnet (46630) only");
        sender = msg.sender;
        seedEth = vm.envOr("NOIRVE_SEED_ETH", uint256(0));
        address owner = vm.envOr("NOIRVE_OWNER", sender);
        address feeRecipient = vm.envOr("NOIRVE_FEE_RECIPIENT", sender);

        vm.startBroadcast(sender);

        toks.push(Tok("ETH", "Ether", 1470e6, WETH_TESTNET, 18));
        _tok("tUSD", "Test USD", 1e6, 6);
        _tok("tNVDA", "Test NVIDIA", 180e6, 18);
        _tok("tTSLA", "Test Tesla", 351e6, 18);
        _tok("tAAPL", "Test Apple", 340e6, 18);
        _tok("tSPY", "Test S&P 500 ETF", 710e6, 18);
        _tok("tMSFT", "Test Microsoft", 520e6, 18);
        _tok("tAMZN", "Test Amazon", 230e6, 18);

        address[] memory quotes = new address[](2);
        quotes[0] = toks[1].addr; // tUSD
        quotes[1] = WETH_TESTNET;
        // Owner is the deployer while seeding; ownership is offered at the end.
        dep = deploy(sender, feeRecipient, sender, WETH_TESTNET, quotes);

        pools.push(Pool(0, 1, 10, 20_000)); // ETH/tUSD
        for (uint256 i = 2; i < toks.length; ++i) {
            pools.push(Pool(i, 1, 20, 50_000)); // tSTOCK/tUSD
        }
        for (uint256 i; i < pools.length; ++i) {
            _seed(i);
        }

        if (owner != sender) dep.factory.transferOwnership(owner);
        vm.stopBroadcast();

        if (owner != sender) console.log("Ownership offered to", owner, "- it must call acceptOwnership()");
        _write();
        return dep;
    }

    function _tok(string memory s, string memory n, uint256 p, uint8 dec) internal {
        TestnetToken t = new TestnetToken(string.concat(n, " (NOIRVE test, no value)"), s, dec, 1_000_000);
        toks.push(Tok(s, n, p, address(t), dec));
    }

    function _seed(uint256 i) internal {
        Pool memory p = pools[i];
        Tok memory x = toks[p.x];
        Tok memory y = toks[p.y];

        // raw price = (USD_x / USD_y) * 10^(decY - decX)
        uint256 price128 = ((x.priceMicro * 10 ** y.decimals) << 128) / (y.priceMicro * 10 ** x.decimals);
        uint24 activeId = PriceHelper.getIdFromPrice(price128, p.binStep);
        dep.factory.createLBPair(IERC20(x.addr), IERC20(y.addr), activeId, p.binStep);

        uint256 amountX = p.usdValue * 1e6 * 10 ** x.decimals / 2 / x.priceMicro;
        uint256 amountY = p.usdValue * 1e6 * 10 ** y.decimals / 2 / y.priceMicro;

        bool withX = true;
        if (x.addr == WETH_TESTNET) {
            // real testnet ETH: only what the deployer chose to wrap
            amountX = seedEth;
            withX = seedEth > 0;
            if (withX) {
                (bool ok,) = WETH_TESTNET.call{value: seedEth}(abi.encodeWithSignature("deposit()"));
                require(ok, "WETH deposit failed");
            }
        } else {
            TestnetToken(x.addr).faucet(sender, amountX);
        }
        if (withX) IERC20(x.addr).approve(address(dep.router), type(uint256).max);
        TestnetToken(y.addr).faucet(sender, amountY);
        IERC20(y.addr).approve(address(dep.router), type(uint256).max);

        ILBRouter.LiquidityParameters memory lp = _spot(withX);
        lp.tokenX = IERC20(x.addr);
        lp.tokenY = IERC20(y.addr);
        lp.binStep = p.binStep;
        lp.amountX = amountX;
        lp.amountY = amountY;
        lp.activeIdDesired = activeId;
        dep.router.addLiquidity(lp);
    }

    /// Spot shape over activeId +/- R. Without X, only the bins at and below the price get liquidity.
    function _spot(bool withX) internal view returns (ILBRouter.LiquidityParameters memory lp) {
        uint256 n = withX ? 2 * uint256(R) + 1 : uint256(R) + 1;
        lp.deltaIds = new int256[](n);
        lp.distributionX = new uint256[](n);
        lp.distributionY = new uint256[](n);
        uint256 share = uint256(1e18) / (uint256(R) + 1);
        for (uint256 k; k < n; ++k) {
            int256 d = int256(k) - int256(uint256(R));
            lp.deltaIds[k] = d;
            if (withX && d >= 0) lp.distributionX[k] = share;
            if (d <= 0) lp.distributionY[k] = share;
        }
        lp.to = sender;
        lp.refundTo = sender;
        lp.deadline = block.timestamp + 1800;
    }

    function _write() internal {
        string memory j = string.concat(
            '{"chainId":46630,"startBlock":',
            vm.toString(block.number),
            ',"chainName":"Robinhood Chain testnet","quote":"tUSD","rpc":"https://rpc.testnet.chain.robinhood.com",',
            '"explorer":"https://explorer.testnet.chain.robinhood.com","contracts":{"factory":"',
            vm.toString(address(dep.factory)),
            '","router":"',
            vm.toString(address(dep.router)),
            '","quoter":"',
            vm.toString(address(dep.quoter)),
            '","lens":"',
            vm.toString(address(dep.lens)),
            '"},"tokens":['
        );
        for (uint256 i; i < toks.length; ++i) {
            j = string.concat(
                j,
                i == 0 ? "" : ",",
                '{"symbol":"',
                toks[i].symbol,
                '","name":"',
                toks[i].name,
                '","address":"',
                vm.toString(toks[i].addr),
                '","decimals":',
                vm.toString(uint256(toks[i].decimals)),
                ',"usd":',
                vm.toString(toks[i].priceMicro),
                "}"
            );
        }
        j = string.concat(j, "]}");
        vm.writeFile("deployments/testnet.json", j);
        console.log("wrote deployments/testnet.json, pools:", pools.length);
    }
}
