// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {NoirveTest, ERC20Mock, ILBPair, ILBRouter, IERC20} from "./Noirve.t.sol";
import {NoirveVault} from "src/noirve/NoirveVault.sol";
import {NoirStockVault} from "src/noirve/NoirStockVault.sol";
import {TimelockedExit} from "src/noirve/TimelockedExit.sol";
import {NoirvePresets} from "src/noirve/NoirvePresets.sol";
import {ILBFactory} from "src/interfaces/ILBFactory.sol";

contract FakePair {
    IERC20 public getTokenX;
    IERC20 public getTokenY;
    uint16 public getBinStep = 125;

    constructor(IERC20 x, IERC20 y) {
        getTokenX = x;
        getTokenY = y;
    }
}

contract NoirveVaultTest is NoirveTest {
    NoirveVault vault;
    ILBPair pair;
    address owner_ = makeAddr("vaultOwner");
    address keeper = makeAddr("keeper");

    function _start() internal {
        vault = new NoirveVault(ILBFactory(address(d.factory)), owner_, keeper);
        d.factory.setFeeRecipient(address(vault));
        pair = _poolWithLiquidity(alice, 125);
        vault.startHistory(pair);
    }

    function _swap(ERC20Mock a, ERC20Mock b, uint256 amount) internal {
        a.mint(bob, amount);
        vm.startPrank(bob);
        a.approve(address(d.router), type(uint256).max);
        d.router.swapExactTokensForTokens(amount, 0, _path(a, b, 125), bob, block.timestamp);
        vm.stopPrank();
    }

    function _trade() internal {
        _swap(usdg, noir, 2_000e18);
        _swap(noir, usdg, 1_500e18);
    }

    /// Let the price sit still for a full averaging window.
    function _settle() internal {
        vm.warp(vm.getBlockTimestamp() + 10 minutes);
    }

    function _compound(uint24 width) internal {
        _settle();
        uint24 id = pair.getActiveId();
        vm.prank(keeper);
        vault.compound(pair, width, id, 0, type(uint256).max, type(uint256).max);
    }

    function _vaultShares(uint24 around) internal view returns (uint256 bins) {
        for (uint24 i = ID_ONE - around; i <= ID_ONE + around; ++i) {
            if (pair.balanceOf(address(vault), i) > 0) ++bins;
        }
    }

    function test_Vault_AnyoneCanCollect() public {
        _start();
        _trade();
        (uint128 fx, uint128 fy) = pair.getProtocolFees();
        assertGt(fx, 0);
        assertGt(fy, 0);
        vm.prank(bob);
        vault.collect(pair);
        assertEq(noir.balanceOf(address(vault)), fx - 1);
        assertEq(usdg.balanceOf(address(vault)), fy - 1);
    }

    function test_Vault_CompoundPutsFeesBackAsLiquidity() public {
        _start();
        _trade();
        (uint128 rx0, uint128 ry0) = pair.getReserves();
        (uint128 fx, uint128 fy) = pair.getProtocolFees();
        uint24 before = pair.getActiveId();
        _compound(5);
        (uint128 rx1, uint128 ry1) = pair.getReserves();
        assertEq(pair.getActiveId(), before, "price does not move");
        assertEq(_vaultShares(30), 10, "five bins each side");
        assertApproxEqAbs(rx1 - rx0, fx, 20, "all X fees are liquidity now");
        assertApproxEqAbs(ry1 - ry0, fy, 20, "all Y fees are liquidity now");
        assertLe(noir.balanceOf(address(vault)), 20);
        assertLe(usdg.balanceOf(address(vault)), 20);
    }

    /// The vault's own liquidity earns from later trades: the loop works.
    function test_Vault_LoopEarns() public {
        _start();
        _trade();
        _compound(5);
        uint24 a = pair.getActiveId();
        uint256[] memory ids = new uint256[](10);
        for (uint24 i = 1; i <= 5; ++i) {
            ids[2 * i - 2] = a - i;
            ids[2 * i - 1] = a + i;
        }
        uint256 v0 = _value(ids);
        for (uint256 k; k < 6; ++k) _trade();
        assertGt(_value(ids), v0, "worth more in 1:1 terms after round trips");
    }

    function _value(uint256[] memory ids) internal view returns (uint256 v) {
        for (uint256 i; i < ids.length; ++i) {
            (uint128 x, uint128 y) = pair.getBin(uint24(ids[i]));
            uint256 s = pair.totalSupply(ids[i]);
            v += (uint256(x) + y) * pair.balanceOf(address(vault), ids[i]) / s;
        }
    }

    function test_Vault_PullAndPlaceAgain() public {
        _start();
        _trade();
        _compound(3);
        uint24 a = pair.getActiveId();
        uint256[] memory ids = new uint256[](6);
        for (uint24 i = 1; i <= 3; ++i) {
            ids[2 * i - 2] = a - i;
            ids[2 * i - 1] = a + i;
        }
        vm.prank(keeper);
        vault.pull(pair, ids);
        assertEq(_vaultShares(30), 0);
        assertGt(noir.balanceOf(address(vault)), 0);
        _compound(8);
        assertEq(_vaultShares(40), 16);
    }

    function test_Vault_OneSidedFees() public {
        _start();
        _swap(usdg, noir, 1_000e18);
        _compound(4);
        assertEq(_vaultShares(30), 4, "only the side it has");
    }

    function test_Vault_OnlyKeeperOrOwner() public {
        _start();
        _trade();
        uint24 id = pair.getActiveId();
        vm.prank(bob);
        vm.expectRevert(NoirveVault.NoirveVault__NotKeeper.selector);
        vault.compound(pair, 5, id, 0, type(uint256).max, type(uint256).max);
        vm.prank(bob);
        vm.expectRevert(NoirveVault.NoirveVault__NotKeeper.selector);
        vault.pull(pair, new uint256[](1));
        _settle();
        vm.prank(owner_);
        vault.compound(pair, 5, id, 0, type(uint256).max, type(uint256).max);
    }

    function test_Vault_RefusesAMovedPrice() public {
        _start();
        uint24 id = pair.getActiveId();
        _swap(usdg, noir, 3_000e18);
        uint24 now_ = pair.getActiveId();
        assertGt(now_, id);
        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(NoirveVault.NoirveVault__PriceMoved.selector, now_));
        vault.compound(pair, 5, id, 0, type(uint256).max, type(uint256).max);
    }

    /// A stolen keeper key pushes the price and compounds in the same block, or soon after: refused.
    function test_Vault_RefusesAPushedPriceEvenFromTheKeeper() public {
        _start();
        _trade();
        _settle();
        _swap(noir, usdg, 4_000e18);
        _settle();
        uint24 calm = pair.getActiveId();
        _swap(usdg, noir, 7_000e18);
        uint24 pushed = pair.getActiveId();
        assertGt(pushed, calm + 5);
        assertEq(vault.averageId(pair), calm, "same block does not move the average");
        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(NoirveVault.NoirveVault__FarFromAverage.selector, pushed, calm));
        vault.compound(pair, 5, pushed, 0, type(uint256).max, type(uint256).max);

        vm.warp(vm.getBlockTimestamp() + 1 minutes);
        uint24 avg = vault.averageId(pair);
        assertEq(avg, uint24((uint256(calm) * 540 + uint256(pushed) * 60) / 600), "time weighted");
        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(NoirveVault.NoirveVault__FarFromAverage.selector, pushed, avg));
        vault.compound(pair, 5, pushed, 0, type(uint256).max, type(uint256).max);

        _compound(5); // held for the whole window: accepted
        assertGt(_vaultShares(60), 0);
    }

    /// The oracle is switched on only after the price was pushed: what it says about the past is not used.
    function test_Vault_NeedsItsOwnPriceHistory() public {
        _start();
        ILBPair p = _poolWithLiquidity(alice, 80);
        noir.mint(address(vault), 1e18);
        uint24 id = p.getActiveId();
        vm.startPrank(keeper);
        vm.expectRevert(NoirveVault.NoirveVault__NoPriceHistory.selector);
        vault.compound(p, 5, id, 0, type(uint256).max, 0);
        p.increaseOracleLength(20);
        vm.warp(vm.getBlockTimestamp() + 1 days);
        vm.expectRevert(NoirveVault.NoirveVault__NoPriceHistory.selector);
        vault.compound(p, 5, id, 0, type(uint256).max, 0);
        vault.startHistory(p);
        vm.expectRevert(NoirveVault.NoirveVault__AlreadyStarted.selector);
        vault.startHistory(p);
        vm.warp(vm.getBlockTimestamp() + 10 minutes - 1);
        vm.expectRevert(NoirveVault.NoirveVault__NoPriceHistory.selector);
        vault.compound(p, 5, id, 0, type(uint256).max, 0);
        vm.warp(vm.getBlockTimestamp() + 1);
        vault.compound(p, 5, id, 0, type(uint256).max, 0);
        vm.stopPrank();
    }

    /// Many trades wrap the oracle's ring several times: the window is always covered and exact.
    function testFuzz_Vault_AverageMatchesHandCount(uint256 seed) public {
        _start();
        uint256 n = 60;
        uint256[] memory at = new uint256[](n);
        uint24[] memory ids = new uint24[](n);
        for (uint256 i; i < n; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            vm.warp(vm.getBlockTimestamp() + 1 + r % 200);
            uint24 id = pair.getActiveId();
            if (id < ID_ONE - 2 || (id <= ID_ONE + 2 && r >> 128 & 1 == 0)) _swap(usdg, noir, 1e18 + (r >> 8) % 1_500e18);
            else _swap(noir, usdg, 1e18 + (r >> 8) % 1_500e18);
            at[i] = vm.getBlockTimestamp();
            ids[i] = pair.getActiveId();
        }
        uint256 end = vm.getBlockTimestamp() + seed % 300;
        vm.warp(end);
        uint256 sum;
        for (uint256 i; i < n; ++i) {
            uint256 a = at[i] > end - 600 ? at[i] : end - 600;
            uint256 b = i + 1 < n ? at[i + 1] : end;
            if (b > a) sum += (b - a) * ids[i];
        }
        assertApproxEqAbs(vault.averageId(pair), sum / 600, 1);
    }

    function test_Vault_RefusesBadWidthEmptyAndFakePair() public {
        _start();
        uint24 id = pair.getActiveId();
        vm.startPrank(keeper);
        vm.expectRevert(NoirveVault.NoirveVault__BadWidth.selector);
        vault.compound(pair, 0, id, 0, 1, 1);
        vm.expectRevert(NoirveVault.NoirveVault__BadWidth.selector);
        vault.compound(pair, 26, id, 0, 1, 1);
        vm.expectRevert(NoirveVault.NoirveVault__NothingToAdd.selector);
        vault.compound(pair, 5, id, 0, type(uint256).max, type(uint256).max);
        vm.stopPrank();
        ILBPair fake = ILBPair(address(new FakePair(IERC20(address(noir)), IERC20(address(usdg)))));
        vm.expectRevert(NoirveVault.NoirveVault__UnknownPair.selector);
        vault.collect(fake);
        vm.prank(keeper);
        vm.expectRevert(NoirveVault.NoirveVault__UnknownPair.selector);
        vault.compound(fake, 5, id, 0, type(uint256).max, type(uint256).max);
    }

    function test_Vault_ExitNeedsSevenDays() public {
        _start();
        usdg.mint(address(vault), 100e18);
        vm.prank(keeper);
        vm.expectRevert();
        vault.announceExit(IERC20(address(usdg)), keeper, 1);
        vm.startPrank(owner_);
        uint256 id = vault.announceExit(IERC20(address(usdg)), treasury, 60e18);
        uint256 ready = block.timestamp + 7 days;
        vm.warp(ready - 1);
        vm.expectRevert(abi.encodeWithSelector(TimelockedExit.Exit__TooEarly.selector, ready));
        vault.executeExit(id);
        vm.warp(ready);
        vault.executeExit(id);
        assertEq(usdg.balanceOf(treasury), 60e18);
        vm.expectRevert(TimelockedExit.Exit__NoSuchExit.selector);
        vault.executeExit(id);
        uint256 id2 = vault.announceExit(IERC20(address(usdg)), treasury, 40e18);
        vault.cancelExit(id2);
        vm.warp(ready + 30 days);
        vm.expectRevert(TimelockedExit.Exit__NoSuchExit.selector);
        vault.executeExit(id2);
        vm.stopPrank();
    }

    function test_Vault_OwnerHandoverIsTwoStep() public {
        _start();
        vm.prank(owner_);
        vault.transferOwnership(alice);
        assertEq(vault.owner(), owner_);
        vm.prank(alice);
        vault.acceptOwnership();
        assertEq(vault.owner(), alice);
    }

    /// For any trade size and width: nothing is lost, the price stays, nobody else is paid.
    function testFuzz_Vault_CompoundConserves(uint256 inY, uint256 inX, uint8 w) public {
        _start();
        inY = bound(inY, 1e15, 4_000e18);
        inX = bound(inX, 1e15, 4_000e18);
        uint24 width = uint24(bound(w, 1, 25));
        _swap(usdg, noir, inY);
        _swap(noir, usdg, inX);
        uint256 px = noir.balanceOf(address(pair)) + noir.balanceOf(address(vault));
        uint256 py = usdg.balanceOf(address(pair)) + usdg.balanceOf(address(vault));
        uint24 before = pair.getActiveId();
        (uint128 fx, uint128 fy) = pair.getProtocolFees();
        _compound(width);
        assertEq(noir.balanceOf(address(pair)) + noir.balanceOf(address(vault)), px);
        assertEq(usdg.balanceOf(address(pair)) + usdg.balanceOf(address(vault)), py);
        assertEq(pair.getActiveId(), before);
        // dust: 1e18 / width rounds down (at most width parts in 1e18), plus rounding in each bin
        assertLe(noir.balanceOf(address(vault)), uint256(fx) * width / 1e18 + 2 * uint256(width) + 1);
        assertLe(usdg.balanceOf(address(vault)), uint256(fy) * width / 1e18 + 2 * uint256(width) + 1);
    }

    // ---------------------------------------------------------------- $NOIR / stock pairs
    // Here `usdg` plays the stock token.

    NoirStockVault stocks;

    function _startNoir() internal {
        _start();
        stocks = new NoirStockVault(owner_);
        vm.startPrank(owner_);
        vault.setNoir(IERC20(address(noir)), address(stocks));
        vault.addNoirPair(pair);
        vm.stopPrank();
    }

    /// For any trades: all $NOIR fees burned, all stock fees in the stock vault, not one unit elsewhere,
    /// and what the vault holds for other pools is not touched.
    function testFuzz_Noir_BurnsNoirKeepsStock(uint256 inY, uint256 inX, uint256 oldX, uint256 oldY) public {
        _startNoir();
        _swap(usdg, noir, bound(inY, 1e15, 4_000e18));
        _swap(noir, usdg, bound(inX, 1e15, 4_000e18));
        oldX = bound(oldX, 0, 1e24);
        oldY = bound(oldY, 0, 1e24);
        noir.mint(address(vault), oldX);
        usdg.mint(address(vault), oldY);
        (uint128 fx, uint128 fy) = pair.getProtocolFees();
        assertGt(fx, 1);
        assertGt(fy, 1);
        vm.prank(bob); // anyone
        vault.collect(pair);
        assertEq(noir.balanceOf(vault.BURN()), fx - 1, "burned");
        assertEq(usdg.balanceOf(address(stocks)), fy - 1, "kept");
        assertEq(noir.balanceOf(address(vault)), oldX, "other pools' tokens untouched");
        assertEq(usdg.balanceOf(address(vault)), oldY, "other pools' tokens untouched");
    }

    function test_Noir_CollectWithNothingWaiting() public {
        _startNoir();
        vault.collect(pair);
        assertEq(noir.balanceOf(vault.BURN()), 0);
    }

    function test_Noir_WorksWithNoirAsTokenY() public {
        _start();
        stocks = new NoirStockVault(owner_);
        vm.startPrank(owner_);
        vault.setNoir(IERC20(address(usdg)), address(stocks)); // now token Y is $NOIR
        vault.addNoirPair(pair);
        vm.stopPrank();
        _trade();
        (uint128 fx, uint128 fy) = pair.getProtocolFees();
        vault.collect(pair);
        assertEq(usdg.balanceOf(vault.BURN()), fy - 1);
        assertEq(noir.balanceOf(address(stocks)), fx - 1);
    }

    function test_Noir_SetOnceOwnerOnlyAndChecked() public {
        _start();
        stocks = new NoirStockVault(owner_);
        vm.prank(keeper);
        vm.expectRevert();
        vault.setNoir(IERC20(address(noir)), address(stocks));
        vm.prank(keeper);
        vm.expectRevert();
        vault.addNoirPair(pair);
        ILBPair other = d.factory.createLBPair(IERC20(address(weth)), IERC20(address(usdg)), ID_ONE, 80);
        vm.startPrank(owner_);
        vm.expectRevert(NoirveVault.NoirveVault__NotANoirPair.selector);
        vault.addNoirPair(pair); // $NOIR not named yet
        vm.expectRevert(NoirveVault.NoirveVault__ZeroAddress.selector);
        vault.setNoir(IERC20(address(noir)), address(0));
        vault.setNoir(IERC20(address(noir)), address(stocks));
        vm.expectRevert(NoirveVault.NoirveVault__NoirAlreadySet.selector);
        vault.setNoir(IERC20(address(noir)), owner_);
        vm.expectRevert(NoirveVault.NoirveVault__NotANoirPair.selector);
        vault.addNoirPair(other);
        vm.stopPrank();
        ILBPair fake = ILBPair(address(new FakePair(IERC20(address(noir)), IERC20(address(usdg)))));
        vm.prank(owner_);
        vm.expectRevert(NoirveVault.NoirveVault__UnknownPair.selector);
        vault.addNoirPair(fake);
    }

    function test_Noir_CannotBeCompounded() public {
        _startNoir();
        _trade();
        _settle();
        uint24 id = pair.getActiveId();
        vm.prank(keeper);
        vm.expectRevert(NoirveVault.NoirveVault__NoirPair.selector);
        vault.compound(pair, 5, id, 0, type(uint256).max, type(uint256).max);
    }

    /// The highest share Liquidity Book allows, 25%, set on this one pair as on testnet.
    function test_Noir_QuarterOfTheFeeIsRouted() public {
        _startNoir();
        NoirvePresets.Preset memory p = NoirvePresets.get(125);
        d.factory.setFeesParametersOnPair(
            IERC20(address(noir)), IERC20(address(usdg)), 125, p.baseFactor, p.filterPeriod, p.decayPeriod,
            p.reductionFactor, p.variableFeeControl, 2_500, p.maxVolatilityAccumulator
        );
        _swap(usdg, noir, 100e18); // stays inside the active bin: base fee only, 1.14%
        vault.collect(pair);
        assertApproxEqRel(usdg.balanceOf(address(stocks)), 100e18 * 114 / 10_000 / 4, 1e14);
    }

    function test_StockVault_ThirtyDayExitOwnerOnly() public {
        _startNoir();
        _trade();
        vault.collect(pair);
        uint256 held = usdg.balanceOf(address(stocks));
        vm.prank(keeper);
        vm.expectRevert();
        stocks.announceExit(IERC20(address(usdg)), keeper, held);
        vm.startPrank(owner_);
        uint256 id = stocks.announceExit(IERC20(address(usdg)), treasury, held);
        uint256 ready = vm.getBlockTimestamp() + 30 days;
        vm.warp(ready - 1);
        vm.expectRevert(abi.encodeWithSelector(TimelockedExit.Exit__TooEarly.selector, ready));
        stocks.executeExit(id);
        vm.warp(ready);
        stocks.executeExit(id);
        vm.stopPrank();
        assertEq(usdg.balanceOf(treasury), held);
    }
}
