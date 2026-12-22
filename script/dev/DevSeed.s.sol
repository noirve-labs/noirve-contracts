// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Script.sol";

import {NoirveDeployer} from "../deploy-noirve.s.sol";
import {ILBRouter} from "src/interfaces/ILBRouter.sol";
import {ILBPair} from "src/interfaces/ILBPair.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PriceHelper} from "src/libraries/PriceHelper.sol";
import {DevToken, DevWETH} from "./DevToken.sol";

/**
 * LOCAL DEV ONLY (anvil, chain id 31337). Deploys NOIRVE + test tokens + seeded pools and
 * writes deployments/local.json for app.html. Run against an unlocked anvil account:
 *
 *   anvil
 *   forge script script/dev/DevSeed.s.sol --rpc-url http://127.0.0.1:8545 --unlocked --sender 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266 --broadcast
 */
contract DevSeed is NoirveDeployer {
    uint24 constant R = 30; // bins on each side of the active bin

    struct Tok {
        string symbol;
        string name;
        uint256 priceMicro; // USD price * 1e6
        address addr;
        uint8 decimals;
    }

    struct Pool {
        uint256 x;
        uint256 y;
        uint16 binStep;
        uint256 usdValue;
        address pair;
    }

    Tok[] toks;
    Pool[] pools;
    Deployed dep;
    address sender;

    function run() external override returns (Deployed memory) {
        require(block.chainid == 31337, "DevSeed: local anvil only");
        sender = msg.sender;
        vm.startBroadcast(sender);

        DevWETH weth = new DevWETH();
        weth.deposit{value: 1_500 ether}();
        toks.push(Tok("ETH", "Ether", 1470e6, address(weth), 18));
        _tokD("USDG", "Global Dollar", 1e6, 6); // 6 decimals like the real USDG
        _tok("NOIR", "NOIRVE (dev)", 100);
        _stocks();

        address[] memory quotes = new address[](2);
        quotes[0] = toks[1].addr; // USDG
        quotes[1] = toks[0].addr; // WETH
        dep = deploy(sender, sender, sender, address(weth), quotes);

        IERC20(address(weth)).approve(address(dep.router), type(uint256).max);

        pools.push(Pool(0, 1, 10, 2_000_000, address(0))); // ETH/USDG
        pools.push(Pool(2, 1, 125, 150_000, address(0))); // NOIR/USDG
        pools.push(Pool(2, 0, 100, 100_000, address(0))); // NOIR/ETH
        for (uint256 i = 3; i < toks.length; ++i) {
            pools.push(Pool(i, 1, 20, 300_000, address(0))); // STOCK/USDG
        }
        pools.push(Pool(_find("TSLA"), 0, 20, 200_000, address(0))); // TSLA/ETH

        for (uint256 i; i < pools.length; ++i) {
            _seed(i);
        }
        vm.stopBroadcast();

        _write();
        return dep;
    }

    function _stocks() internal {
        _tok("NVDA", "NVIDIA", 180e6);
        _tok("SPCX", "SpaceX", 145e6);
        _tok("USO", "US Oil Fund", 78e6);
        _tok("ANT", "Anthropic", 121e6);
        _tok("GLD", "Gold Trust", 341e6);
        _tok("TSLA", "Tesla", 351e6);
        _tok("QQQ", "Nasdaq-100 ETF", 644e6);
        _tok("CRCL", "Circle", 45e6);
        _tok("SPY", "S&P 500 ETF", 710e6);
        _tok("META", "Meta", 690e6);
        _tok("MRNA", "Moderna", 28e6);
        _tok("HIMS", "Hims & Hers", 52e6);
        _tok("RDDT", "Reddit", 210e6);
        _tok("AAPL", "Apple", 340e6);
        _tok("AMD", "AMD", 160e6);
        _tok("SLV", "Silver Trust", 31e6);
        _tok("GOOGL", "Alphabet", 271e6);
        _tok("SGOV", "0-3M Treasury", 100_500_000);
        _tok("GME", "GameStop", 21e6);
        _tok("LLY", "Eli Lilly", 780e6);
        _tok("NFLX", "Netflix", 1200e6);
        _tok("MSTR", "Strategy", 380e6);
        _tok("PLTR", "Palantir", 150e6);
        _tok("NU", "Nu Holdings", 15e6);
        _tok("AMC", "AMC", 3e6);
        _tok("TSM", "Taiwan Semi", 280e6);
        _tok("RBLX", "Roblox", 120e6);
        _tok("IBM", "IBM", 290e6);
    }

    function _tok(string memory s, string memory n, uint256 p) internal {
        _tokD(s, n, p, 18);
    }

    function _tokD(string memory s, string memory n, uint256 p, uint8 dec) internal {
        DevToken t = new DevToken(string.concat(n, " (dev)"), s, dec);
        toks.push(Tok(s, n, p, address(t), dec));
    }

    function _find(string memory s) internal view returns (uint256) {
        for (uint256 i; i < toks.length; ++i) {
            if (keccak256(bytes(toks[i].symbol)) == keccak256(bytes(s))) return i;
        }
        revert("unknown token");
    }

    function _seed(uint256 i) internal {
        Pool storage p = pools[i];
        address tx_ = toks[p.x].addr;
        address ty = toks[p.y].addr;

        // raw price = (USD_x / USD_y) * 10^(decY - decX)
        uint256 price128 =
            ((toks[p.x].priceMicro * 10 ** toks[p.y].decimals) << 128) / (toks[p.y].priceMicro * 10 ** toks[p.x].decimals);
        uint24 activeId = PriceHelper.getIdFromPrice(price128, p.binStep);
        p.pair = address(dep.factory.createLBPair(IERC20(tx_), IERC20(ty), activeId, p.binStep));

        uint256 amountX = p.usdValue * 1e6 * 10 ** toks[p.x].decimals / 2 / toks[p.x].priceMicro;
        uint256 amountY = p.usdValue * 1e6 * 10 ** toks[p.y].decimals / 2 / toks[p.y].priceMicro;
        _fund(p.x, amountX);
        _fund(p.y, amountY);

        ILBRouter.LiquidityParameters memory lp = _spot();
        lp.tokenX = IERC20(tx_);
        lp.tokenY = IERC20(ty);
        lp.binStep = p.binStep;
        lp.amountX = amountX;
        lp.amountY = amountY;
        lp.activeIdDesired = activeId;
        dep.router.addLiquidity(lp);
    }

    /// spot shape over activeId +/- R
    function _spot() internal view returns (ILBRouter.LiquidityParameters memory lp) {
        uint256 n = 2 * uint256(R) + 1;
        lp.deltaIds = new int256[](n);
        lp.distributionX = new uint256[](n);
        lp.distributionY = new uint256[](n);
        uint256 share = uint256(1e18) / (uint256(R) + 1);
        for (uint256 k; k < n; ++k) {
            int256 d = int256(k) - int256(uint256(R));
            lp.deltaIds[k] = d;
            if (d >= 0) lp.distributionX[k] = share;
            if (d <= 0) lp.distributionY[k] = share;
        }
        lp.to = sender;
        lp.refundTo = sender;
        lp.deadline = block.timestamp + 600;
    }

    function _fund(uint256 t, uint256 amount) internal {
        if (t == 0) return; // WETH: deposited up front
        DevToken(toks[t].addr).faucet(sender, amount);
        IERC20(toks[t].addr).approve(address(dep.router), type(uint256).max);
    }

    function _write() internal {
        string memory j = string.concat(
            '{"chainId":31337,"rpc":"http://127.0.0.1:8545","contracts":{"factory":"',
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
        vm.writeFile("deployments/local.json", j);
        console.log("wrote deployments/local.json, pools:", pools.length);
    }
}
