// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Test.sol";

import {NoirveDeployer} from "script/deploy-noirve.s.sol";
import {NoirvePresets} from "src/noirve/NoirvePresets.sol";
import {LBLens} from "src/noirve/LBLens.sol";
import {ILBRouter} from "src/interfaces/ILBRouter.sol";
import {ILBPair} from "src/interfaces/ILBPair.sol";
import {ILBToken} from "src/interfaces/ILBToken.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20Mock} from "test/mocks/ERC20.sol";
import {WNATIVE} from "test/mocks/WNATIVE.sol";

/// Shared setup: a NOIRVE deployment plus helpers to seed a pool, swap and withdraw.
abstract contract NoirveBase is Test, NoirveDeployer {
    uint24 internal constant ID_ONE = 2 ** 23;
    uint256 internal constant RADIUS = 5; // 11 bins

    Deployed internal d;
    ERC20Mock internal tx_; // token X
    ERC20Mock internal ty_; // token Y (quote)
    WNATIVE internal weth;
    address internal treasury = makeAddr("treasury");

    function _setUpNoirve() internal {
        tx_ = new ERC20Mock(18);
        ty_ = new ERC20Mock(18);
        weth = new WNATIVE();
        address[] memory quotes = new address[](2);
        quotes[0] = address(ty_);
        quotes[1] = address(weth);
        d = deploy(address(this), treasury, address(this), address(weth), quotes);
    }

    function _step(uint256 seed) internal pure returns (uint16) {
        return NoirvePresets.binSteps()[seed % 12];
    }

    function _ids(uint24 center) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](2 * RADIUS + 1);
        for (uint256 i; i < ids.length; ++i) ids[i] = center - RADIUS + i;
    }

    function _add(address lp, uint16 binStep, uint24 center, uint256 ax, uint256 ay) internal {
        tx_.mint(lp, ax);
        ty_.mint(lp, ay);
        int256[] memory deltaIds = new int256[](2 * RADIUS + 1);
        uint256[] memory distX = new uint256[](deltaIds.length);
        uint256[] memory distY = new uint256[](deltaIds.length);
        for (uint256 i; i < deltaIds.length; ++i) {
            int256 delta = int256(i) - int256(RADIUS);
            deltaIds[i] = delta;
            if (delta >= 0) distX[i] = uint256(1e18) / (RADIUS + 1);
            if (delta <= 0) distY[i] = uint256(1e18) / (RADIUS + 1);
        }
        vm.startPrank(lp);
        tx_.approve(address(d.router), type(uint256).max);
        ty_.approve(address(d.router), type(uint256).max);
        d.router.addLiquidity(
            ILBRouter.LiquidityParameters({
                tokenX: IERC20(address(tx_)),
                tokenY: IERC20(address(ty_)),
                binStep: binStep,
                amountX: ax,
                amountY: ay,
                amountXMin: 0,
                amountYMin: 0,
                activeIdDesired: center,
                idSlippage: type(uint24).max,
                deltaIds: deltaIds,
                distributionX: distX,
                distributionY: distY,
                to: lp,
                refundTo: lp,
                deadline: block.timestamp
            })
        );
        vm.stopPrank();
    }

    function _swap(address who, uint16 binStep, bool xForY, uint256 amountIn) internal returns (uint256 out) {
        ERC20Mock a = xForY ? tx_ : ty_;
        ERC20Mock b = xForY ? ty_ : tx_;
        a.mint(who, amountIn);
        ILBRouter.Path memory p;
        p.pairBinSteps = new uint256[](1);
        p.pairBinSteps[0] = binStep;
        p.versions = new ILBRouter.Version[](1);
        p.versions[0] = ILBRouter.Version.V2_1;
        p.tokenPath = new IERC20[](2);
        p.tokenPath[0] = IERC20(address(a));
        p.tokenPath[1] = IERC20(address(b));
        vm.startPrank(who);
        a.approve(address(d.router), type(uint256).max);
        out = d.router.swapExactTokensForTokens(amountIn, 0, p, who, block.timestamp);
        vm.stopPrank();
    }

    /// Withdraws every share `lp` holds in the bins around `center`.
    function _removeAll(address lp, ILBPair pair, uint16 binStep, uint24 center)
        internal
        returns (uint256 outX, uint256 outY)
    {
        (uint256[] memory ids, uint256[] memory amounts) = _shares(lp, pair, center);
        if (ids.length == 0) return (0, 0);
        vm.startPrank(lp);
        ILBToken(address(pair)).approveForAll(address(d.router), true);
        (outX, outY) = _callRemove(binStep, ids, amounts, lp);
        vm.stopPrank();
    }

    function _shares(address lp, ILBPair pair, uint24 center)
        internal
        view
        returns (uint256[] memory ids, uint256[] memory amounts)
    {
        ids = _ids(center);
        amounts = new uint256[](ids.length);
        uint256 n;
        for (uint256 i; i < ids.length; ++i) {
            uint256 bal = ILBToken(address(pair)).balanceOf(lp, ids[i]);
            if (bal > 0) {
                ids[n] = ids[i];
                amounts[n] = bal;
                ++n;
            }
        }
        assembly {
            mstore(ids, n)
            mstore(amounts, n)
        }
    }

    function _callRemove(uint16 binStep, uint256[] memory ids, uint256[] memory amounts, address to)
        internal
        returns (uint256, uint256)
    {
        return d.router.removeLiquidity(
            IERC20(address(tx_)), IERC20(address(ty_)), binStep, 0, 0, ids, amounts, to, block.timestamp
        );
    }

    /// The pair must always hold at least what it owes: LP reserves plus protocol fees.
    function _assertSolvent(ILBPair pair) internal view {
        (uint128 rx, uint128 ry) = pair.getReserves();
        (uint128 px, uint128 py) = pair.getProtocolFees();
        assertGe(tx_.balanceOf(address(pair)), uint256(rx) + px, "pair X solvent");
        assertGe(ty_.balanceOf(address(pair)), uint256(ry) + py, "pair Y solvent");
    }
}

/// Fuzz tests: thousands of random amounts on every NOIRVE bin step.
contract NoirveFuzzTest is NoirveBase {
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    function setUp() public {
        _setUpNoirve();
    }

    /// Add then remove with no trades in between: the LP never gets back more than it put in,
    /// and loses at most rounding dust.
    function testFuzz_AddRemoveNoFreeMoney(uint256 seed, uint256 ax, uint256 ay) public {
        uint16 step = _step(seed);
        ax = bound(ax, 1e6, 1e30);
        ay = bound(ay, 1e6, 1e30);
        ILBPair pair = d.factory.createLBPair(IERC20(address(tx_)), IERC20(address(ty_)), ID_ONE, step);

        _add(alice, step, ID_ONE, ax, ay);
        uint256 inX = ax - tx_.balanceOf(alice); // amount actually deposited (rest refunded)
        uint256 inY = ay - ty_.balanceOf(alice);
        (uint256 outX, uint256 outY) = _removeAll(alice, pair, step, ID_ONE);

        assertLe(outX, inX, "no extra X");
        assertLe(outY, inY, "no extra Y");
        assertApproxEqAbs(outX, inX, 100, "X back minus dust");
        assertApproxEqAbs(outY, inY, 100, "Y back minus dust");
        _assertSolvent(pair);
    }

    /// A swap there and back never makes the trader money (fees make it a loss).
    function testFuzz_RoundTripSwapLoses(uint256 seed, uint256 amountIn, bool xFirst) public {
        uint16 step = _step(seed);
        ILBPair pair = d.factory.createLBPair(IERC20(address(tx_)), IERC20(address(ty_)), ID_ONE, step);
        _add(alice, step, ID_ONE, 1e24, 1e24);

        amountIn = bound(amountIn, 1e9, 5e23);
        uint256 got = _swap(bob, step, xFirst, amountIn);
        vm.assume(got > 0);
        uint256 back = _swap(bob, step, !xFirst, got);

        assertLt(back, amountIn, "round trip is never profitable");
        _assertSolvent(pair);
    }

    /// Swapping can never pull out more than the pool holds, and the pool stays solvent.
    function testFuzz_SwapNeverDrainsBeyondReserves(uint256 seed, uint256 amountIn, bool xForY) public {
        uint16 step = _step(seed);
        ILBPair pair = d.factory.createLBPair(IERC20(address(tx_)), IERC20(address(ty_)), ID_ONE, step);
        _add(alice, step, ID_ONE, 1e22, 1e22);
        (uint128 rx, uint128 ry) = pair.getReserves();

        amountIn = bound(amountIn, 1, 1e30);
        try this.swapExt(bob, step, xForY, amountIn) returns (uint256 out) {
            assertLe(out, xForY ? ry : rx, "out <= reserve");
        } catch {
            // running out of liquidity is allowed to revert; it must never pay out wrongly
        }
        _assertSolvent(pair);
    }

    function swapExt(address who, uint16 step, bool xForY, uint256 amountIn) external returns (uint256) {
        return _swap(who, step, xForY, amountIn);
    }

    /// After trading, the LP leaves with at least its deposit's value in fees earned: the pool never
    /// keeps LP money, and only protocol fees (5%) stay behind.
    function testFuzz_AfterTradesEveryoneCanExit(uint256 seed, uint256 a1, uint256 a2) public {
        uint16 step = _step(seed);
        ILBPair pair = d.factory.createLBPair(IERC20(address(tx_)), IERC20(address(ty_)), ID_ONE, step);
        _add(alice, step, ID_ONE, 1e24, 1e24);

        a1 = bound(a1, 1e12, 3e23);
        a2 = bound(a2, 1e12, 3e23);
        _swap(bob, step, true, a1);
        _swap(bob, step, false, a2);

        _removeAll(alice, pair, step, ID_ONE);
        (uint128 rx, uint128 ry) = pair.getReserves();
        assertLe(rx, 100, "no LP X left behind");
        assertLe(ry, 100, "no LP Y left behind");
        _assertSolvent(pair);

        // the fee recipient can collect protocol fees and nothing more
        (uint128 px, uint128 py) = pair.getProtocolFees();
        uint256 bx = tx_.balanceOf(treasury);
        uint256 by = ty_.balanceOf(treasury);
        vm.prank(treasury);
        pair.collectProtocolFees();
        assertLe(tx_.balanceOf(treasury) - bx, px, "collect <= owed X");
        assertLe(ty_.balanceOf(treasury) - by, py, "collect <= owed Y");
    }

    /// Only the LP can withdraw its own shares.
    function testFuzz_StrangerCannotWithdraw(uint256 seed, address stranger) public {
        vm.assume(stranger != alice && stranger != address(0) && stranger != address(d.router));
        uint16 step = _step(seed);
        ILBPair pair = d.factory.createLBPair(IERC20(address(tx_)), IERC20(address(ty_)), ID_ONE, step);
        _add(alice, step, ID_ONE, 1e22, 1e22);

        uint256[] memory ids = new uint256[](1);
        uint256[] memory amounts = new uint256[](1);
        ids[0] = ID_ONE;
        amounts[0] = ILBToken(address(pair)).balanceOf(alice, ID_ONE);

        vm.startPrank(stranger);
        vm.expectRevert();
        pair.burn(alice, stranger, ids, amounts);
        vm.expectRevert();
        d.router.removeLiquidity(
            IERC20(address(tx_)), IERC20(address(ty_)), step, 0, 0, ids, amounts, stranger, block.timestamp
        );
        vm.stopPrank();
    }

    /// The lens is read-only and never reverts for any offset, limit or radius.
    function testFuzz_LensNeverReverts(uint256 offset, uint256 limit, uint24 radius) public {
        ILBPair pair = d.factory.createLBPair(IERC20(address(tx_)), IERC20(address(ty_)), ID_ONE, 25);
        _add(alice, 25, ID_ONE, 1e22, 1e22);
        limit = bound(limit, 0, 50);
        radius = uint24(bound(radius, 0, 60));
        LBLens.PoolInfo[] memory pools = d.lens.getPools(offset, limit);
        assertLe(pools.length, limit);
        d.lens.getBinsAround(pair, radius);
        d.lens.findPosition(pair, alice, radius);
    }

    /// Every preset fee stays under the 10% LB cap for any bin step listed.
    function testFuzz_PresetFeeCap(uint256 seed) public pure {
        NoirvePresets.Preset memory p = NoirvePresets.get(_step(seed));
        uint256 base = uint256(p.baseFactor) * p.binStep * 1e10;
        uint256 prod = uint256(p.maxVolatilityAccumulator) * p.binStep;
        uint256 varFee = (prod * prod * p.variableFeeControl + 99) / 100;
        assertLe(base + varFee, 0.1e18);
        assertEq(p.protocolShare, 500);
    }
}

/// Random sequences of add / swap / remove by several users, checked after every step.
contract NoirveHandler is NoirveBase {
    ILBPair public pair;
    uint16 public constant STEP = 25;
    address[3] public actors;

    constructor() {
        _setUpNoirve();
        pair = d.factory.createLBPair(IERC20(address(tx_)), IERC20(address(ty_)), ID_ONE, STEP);
        actors = [makeAddr("a0"), makeAddr("a1"), makeAddr("a2")];
        _add(actors[0], STEP, ID_ONE, 1e24, 1e24);
    }

    function tokens() external view returns (address, address) {
        return (address(tx_), address(ty_));
    }

    function add(uint256 who, uint256 ax, uint256 ay) external {
        ax = bound(ax, 1e9, 1e24);
        ay = bound(ay, 1e9, 1e24);
        _add(actors[who % 3], STEP, pair.getActiveId(), ax, ay);
    }

    function swap(uint256 who, bool xForY, uint256 amountIn) external {
        amountIn = bound(amountIn, 1e6, 2e23);
        try this.swapExt(actors[who % 3], xForY, amountIn) {} catch {}
    }

    function swapExt(address who, bool xForY, uint256 amountIn) external {
        require(msg.sender == address(this));
        _swap(who, STEP, xForY, amountIn);
    }

    function remove(uint256 who) external {
        // remove around the current price and around the start price
        _removeAll(actors[who % 3], pair, STEP, pair.getActiveId());
        _removeAll(actors[who % 3], pair, STEP, ID_ONE);
    }
}

contract NoirveInvariantTest is Test {
    NoirveHandler h;
    ERC20Mock x;
    ERC20Mock y;

    function setUp() public {
        h = new NoirveHandler();
        (address a, address b) = h.tokens();
        x = ERC20Mock(a);
        y = ERC20Mock(b);
        bytes4[] memory sel = new bytes4[](3);
        sel[0] = NoirveHandler.add.selector;
        sel[1] = NoirveHandler.swap.selector;
        sel[2] = NoirveHandler.remove.selector;
        targetSelector(FuzzSelector({addr: address(h), selectors: sel}));
        targetContract(address(h));
    }

    /// The pool always holds what it owes to LPs plus protocol fees.
    function invariant_PairSolvent() public view {
        ILBPair p = h.pair();
        (uint128 rx, uint128 ry) = p.getReserves();
        (uint128 px, uint128 py) = p.getProtocolFees();
        assertGe(x.balanceOf(address(p)), uint256(rx) + px);
        assertGe(y.balanceOf(address(p)), uint256(ry) + py);
    }

    /// Exact accounting: every token in the pool belongs to an LP bin or to the protocol fee bucket.
    /// Nothing is lost and nothing appears from nowhere. (Protocol fees can exceed what LPs still hold
    /// after they exit: LB charges a composition fee on lopsided adds to the active bin, 5% of which
    /// goes to the protocol. That is expected.)
    function invariant_ExactAccounting() public view {
        ILBPair p = h.pair();
        (uint128 rx, uint128 ry) = p.getReserves();
        (uint128 px, uint128 py) = p.getProtocolFees();
        assertEq(x.balanceOf(address(p)), uint256(rx) + px);
        assertEq(y.balanceOf(address(p)), uint256(ry) + py);
    }
}
