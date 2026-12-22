// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Test.sol";

import {NoirveDeployer} from "script/deploy-noirve.s.sol";
import {NoirvePresets} from "src/noirve/NoirvePresets.sol";
import {LBLens} from "src/noirve/LBLens.sol";
import {ILBRouter} from "src/interfaces/ILBRouter.sol";
import {ILBPair} from "src/interfaces/ILBPair.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20Mock} from "test/mocks/ERC20.sol";
import {WNATIVE} from "test/mocks/WNATIVE.sol";

contract NoirveTest is Test, NoirveDeployer {
    uint24 constant ID_ONE = 2 ** 23;

    Deployed d;
    ERC20Mock noir;
    ERC20Mock usdg;
    WNATIVE weth;

    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address treasury = makeAddr("treasury");

    function setUp() public {
        noir = new ERC20Mock(18);
        usdg = new ERC20Mock(18); // 18 decimals so bin price 1.0 = 1 USDG per NOIR
        weth = new WNATIVE();

        address[] memory quotes = new address[](2);
        quotes[0] = address(usdg);
        quotes[1] = address(weth);
        d = deploy(address(this), treasury, address(this), address(weth), quotes);
    }

    // ---------- presets ----------

    function test_AllTwelvePresetsOpenWith5PercentShare() public view {
        uint256[] memory open = d.factory.getOpenBinSteps();
        assertEq(open.length, 12, "12 open bin steps");
        uint16[12] memory steps = NoirvePresets.binSteps();
        for (uint256 i; i < steps.length; ++i) {
            (,,,,, uint256 share,, bool isOpen) = d.factory.getPreset(steps[i]);
            assertEq(share, 500, "5% protocol share");
            assertTrue(isOpen, "open");
        }
    }

    function test_BaseFeesMatchSchedule() public view {
        uint16[12] memory steps = NoirvePresets.binSteps();
        // expected base fee in 1e18 (0.02% = 2e14)
        uint256[12] memory fees =
            [uint256(2e14), 3e14, 4e14, 1e15, 15e14, 2e15, 25e14, 4e15, 64e14, 8e15, 114e14, 25e15];
        for (uint256 i; i < steps.length; ++i) {
            (uint256 baseFactor,,,,,,,) = d.factory.getPreset(steps[i]);
            assertEq(baseFactor * steps[i] * 1e10, fees[i], "base fee");
        }
    }

    function test_MaxTotalFeeUnderTenPercent() public view {
        uint16[12] memory steps = NoirvePresets.binSteps();
        for (uint256 i; i < steps.length; ++i) {
            NoirvePresets.Preset memory p = NoirvePresets.get(steps[i]);
            uint256 base = uint256(p.baseFactor) * p.binStep * 1e10;
            uint256 prod = uint256(p.maxVolatilityAccumulator) * p.binStep;
            uint256 varFee = (prod * prod * p.variableFeeControl + 99) / 100;
            assertLe(base + varFee, 0.1e18, "fee cap");
        }
    }

    function test_FeeRecipientAndQuotes() public view {
        assertEq(d.factory.getFeeRecipient(), treasury);
        assertTrue(d.factory.isQuoteAsset(IERC20(address(usdg))));
        assertTrue(d.factory.isQuoteAsset(IERC20(address(weth))));
    }

    // ---------- admin powers after deploy ----------

    /// The deploy hands the factory to a separate owner (a multisig) in two steps, and nobody holds
    /// the hooks-manager role: hooks run on swap, mint and burn, so a bad hook could block withdrawals.
    function test_OwnershipHandoverAndNoHooksManager() public {
        address multisig = makeAddr("multisig");
        address[] memory quotes = new address[](1);
        quotes[0] = address(usdg);
        Deployed memory d2 = deploy(address(this), treasury, multisig, address(weth), quotes);

        assertEq(d2.factory.owner(), address(this), "deployer owns until accepted");
        assertEq(d2.factory.pendingOwner(), multisig, "multisig is pending owner");
        vm.prank(multisig);
        d2.factory.acceptOwnership();
        assertEq(d2.factory.owner(), multisig, "multisig owns");

        bytes32 hooksRole = d2.factory.LB_HOOKS_MANAGER_ROLE();
        assertFalse(d2.factory.hasRole(hooksRole, address(this)), "deployer has no hooks role");
        assertFalse(d2.factory.hasRole(hooksRole, multisig), "owner has no hooks role by default");

        vm.expectRevert();
        d2.factory.setFeeRecipient(alice); // the old deployer has no admin power left
    }

    // ---------- permissionless pool creation on new bin steps ----------

    function test_AnyoneCanCreatePoolOnStep80And125() public {
        vm.startPrank(alice);
        ILBPair p80 = d.router.createLBPair(IERC20(address(noir)), IERC20(address(usdg)), ID_ONE, 80);
        ILBPair p125 = d.factory.createLBPair(IERC20(address(noir)), IERC20(address(weth)), ID_ONE, 125);
        vm.stopPrank();
        assertEq(p80.getBinStep(), 80);
        assertEq(p125.getBinStep(), 125);
        assertEq(d.lens.poolCount(), 2);
    }

    // ---------- full flow: create, add liquidity, swap, protocol fees, lens ----------

    function test_FlowAndLens() public {
        ILBPair pair = _poolWithLiquidity(alice, 125);

        // bob swaps 2_000 USDG -> NOIR, crossing bins
        usdg.mint(bob, 2_000e18);
        vm.startPrank(bob);
        usdg.approve(address(d.router), type(uint256).max);
        uint256 out = d.router.swapExactTokensForTokens(2_000e18, 0, _path(usdg, noir, 125), bob, block.timestamp);
        vm.stopPrank();
        assertGt(out, 0, "swap out");
        assertGt(noir.balanceOf(bob), 0);

        // 5% of fees accrue to the protocol
        (, uint128 protoY) = pair.getProtocolFees();
        assertGt(protoY, 0, "protocol fee in USDG");

        // lens: pool overview
        LBLens.PoolInfo[] memory pools = d.lens.getPools(0, 10);
        assertEq(pools.length, 1);
        assertEq(pools[0].pair, address(pair));
        assertEq(pools[0].binStep, 125);
        assertEq(pools[0].baseFee, 114e14);
        assertEq(pools[0].protocolShare, 500);
        assertGt(pools[0].activeId, ID_ONE, "price moved up");

        // lens: bins for the chart
        LBLens.BinInfo[] memory bins = d.lens.getBinsAround(pair, 5);
        assertEq(bins.length, 11);

        // lens: alice's position
        (LBLens.PositionBin[] memory pos, uint256 tx_, uint256 ty) = d.lens.findPosition(pair, alice, 10);
        assertEq(pos.length, 11, "alice in 11 bins");
        assertGt(tx_, 0);
        assertGt(ty, 2_000e18 * 9 / 10 + 4_000e18, "alice holds bob's USDG + fees");
        assertEq(d.lens.getPools(5, 10).length, 0, "pagination past end");
    }

    function _poolWithLiquidity(address lp, uint16 binStep) internal returns (ILBPair pair) {
        pair = d.factory.createLBPair(IERC20(address(noir)), IERC20(address(usdg)), ID_ONE, binStep);

        noir.mint(lp, 10_000e18);
        usdg.mint(lp, 10_000e18);

        // spot shape: 11 bins, NOIR above the active bin, USDG below
        int256[] memory deltaIds = new int256[](11);
        uint256[] memory distX = new uint256[](11);
        uint256[] memory distY = new uint256[](11);
        for (uint256 i; i < 11; ++i) {
            int256 delta = int256(i) - 5;
            deltaIds[i] = delta;
            if (delta >= 0) distX[i] = uint256(1e18) / 6;
            if (delta <= 0) distY[i] = uint256(1e18) / 6;
        }

        vm.startPrank(lp);
        noir.approve(address(d.router), type(uint256).max);
        usdg.approve(address(d.router), type(uint256).max);
        d.router.addLiquidity(
            ILBRouter.LiquidityParameters({
                tokenX: IERC20(address(noir)),
                tokenY: IERC20(address(usdg)),
                binStep: binStep,
                amountX: 6_000e18,
                amountY: 6_000e18,
                amountXMin: 0,
                amountYMin: 0,
                activeIdDesired: ID_ONE,
                idSlippage: 0,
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

    function _path(ERC20Mock a, ERC20Mock b, uint256 binStep) internal pure returns (ILBRouter.Path memory p) {
        p.pairBinSteps = new uint256[](1);
        p.pairBinSteps[0] = binStep;
        p.versions = new ILBRouter.Version[](1);
        p.versions[0] = ILBRouter.Version.V2_1;
        p.tokenPath = new IERC20[](2);
        p.tokenPath[0] = IERC20(address(a));
        p.tokenPath[1] = IERC20(address(b));
    }
}
