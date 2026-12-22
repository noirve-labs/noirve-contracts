// SPDX-License-Identifier: MIT
// NOIRVE read-only lens for Liquidity Book v2.2 (original LB code by LFJ / Trader Joe, MIT).

pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ILBFactory} from "../interfaces/ILBFactory.sol";
import {ILBPair} from "../interfaces/ILBPair.sol";

/**
 * @title LBLens
 * @notice Read-only helper so the NOIRVE app can load pools, bins and positions in one RPC call.
 * It holds no funds, has no owner and no state-changing functions.
 */
/// @dev ILBFactory declares getLBPairAtIndex without `view`; the real LBFactory implements it as view.
interface IPairAtIndex {
    function getLBPairAtIndex(uint256 index) external view returns (ILBPair);
}

contract LBLens {
    ILBFactory public immutable factory;

    struct PoolInfo {
        address pair;
        address tokenX;
        address tokenY;
        uint16 binStep;
        uint24 activeId;
        uint128 reserveX;
        uint128 reserveY;
        uint256 baseFee; // 1e18 = 100%
        uint256 variableFee; // current variable fee, 1e18 = 100%
        uint16 protocolShare; // basis points of the fee
        uint256 activePrice; // 128.128 fixed point, price of X in Y
        bool ignoredForRouting;
    }

    struct BinInfo {
        uint24 id;
        uint128 reserveX;
        uint128 reserveY;
        uint256 price; // 128.128 fixed point
        uint256 totalSupply;
    }

    struct PositionBin {
        uint24 id;
        uint256 shares;
        uint256 amountX;
        uint256 amountY;
    }

    constructor(ILBFactory factory_) {
        factory = factory_;
    }

    function poolCount() external view returns (uint256) {
        return factory.getNumberOfLBPairs();
    }

    /// @notice Pools in creation order, paginated.
    function getPools(uint256 offset, uint256 limit) external view returns (PoolInfo[] memory pools) {
        uint256 total = factory.getNumberOfLBPairs();
        if (offset >= total) return pools;
        uint256 end = offset + limit > total ? total : offset + limit;
        pools = new PoolInfo[](end - offset);
        for (uint256 i = offset; i < end; ++i) {
            pools[i - offset] = getPool(IPairAtIndex(address(factory)).getLBPairAtIndex(i));
        }
    }

    function getPool(ILBPair pair) public view returns (PoolInfo memory info) {
        info.pair = address(pair);
        info.tokenX = address(pair.getTokenX());
        info.tokenY = address(pair.getTokenY());
        info.binStep = pair.getBinStep();
        info.activeId = pair.getActiveId();
        (info.reserveX, info.reserveY) = pair.getReserves();

        (uint16 baseFactor,,,, uint24 variableFeeControl, uint16 protocolShare,) = pair.getStaticFeeParameters();
        (uint24 volatilityAccumulator,,,) = pair.getVariableFeeParameters();

        info.baseFee = uint256(baseFactor) * info.binStep * 1e10;
        uint256 prod = uint256(volatilityAccumulator) * info.binStep;
        info.variableFee = (prod * prod * variableFeeControl + 99) / 100;
        info.protocolShare = protocolShare;
        info.activePrice = pair.getPriceFromId(info.activeId);
        info.ignoredForRouting = factory.getLBPairInformation(
            IERC20(info.tokenX), IERC20(info.tokenY), info.binStep
        ).ignoredForRouting;
    }

    /// @notice Bins from activeId - radius to activeId + radius (empty bins included, for the chart).
    function getBinsAround(ILBPair pair, uint24 radius) external view returns (BinInfo[] memory bins) {
        uint24 active = pair.getActiveId();
        uint24 from = active > radius ? active - radius : 0;
        uint24 to = uint256(active) + radius > type(uint24).max ? type(uint24).max : active + radius;
        bins = new BinInfo[](uint256(to) - from + 1);
        for (uint256 i; i < bins.length; ++i) {
            bins[i] = _bin(pair, uint24(from + i));
        }
    }

    function getBins(ILBPair pair, uint24[] calldata ids) external view returns (BinInfo[] memory bins) {
        bins = new BinInfo[](ids.length);
        for (uint256 i; i < ids.length; ++i) {
            bins[i] = _bin(pair, ids[i]);
        }
    }

    /// @notice A user's shares in each bin of `ids`, and what those shares are worth in token X and Y.
    function getPosition(ILBPair pair, address user, uint24[] calldata ids)
        external
        view
        returns (PositionBin[] memory position, uint256 totalX, uint256 totalY)
    {
        position = new PositionBin[](ids.length);
        for (uint256 i; i < ids.length; ++i) {
            position[i] = _positionBin(pair, user, ids[i]);
            totalX += position[i].amountX;
            totalY += position[i].amountY;
        }
    }

    /// @notice Scan activeId +/- radius and return only bins where `user` holds shares.
    function findPosition(ILBPair pair, address user, uint24 radius)
        external
        view
        returns (PositionBin[] memory position, uint256 totalX, uint256 totalY)
    {
        uint24 active = pair.getActiveId();
        uint24 from = active > radius ? active - radius : 0;
        uint256 to = uint256(active) + radius > type(uint24).max ? type(uint24).max : uint256(active) + radius;

        PositionBin[] memory tmp = new PositionBin[](to - from + 1);
        uint256 n;
        for (uint256 id = from; id <= to; ++id) {
            PositionBin memory b = _positionBin(pair, user, uint24(id));
            if (b.shares > 0) {
                tmp[n++] = b;
                totalX += b.amountX;
                totalY += b.amountY;
            }
        }
        position = new PositionBin[](n);
        for (uint256 i; i < n; ++i) {
            position[i] = tmp[i];
        }
    }

    function _bin(ILBPair pair, uint24 id) private view returns (BinInfo memory b) {
        b.id = id;
        (b.reserveX, b.reserveY) = pair.getBin(id);
        b.price = pair.getPriceFromId(id);
        b.totalSupply = pair.totalSupply(id);
    }

    function _positionBin(ILBPair pair, address user, uint24 id) private view returns (PositionBin memory b) {
        b.id = id;
        b.shares = pair.balanceOf(user, id);
        if (b.shares == 0) return b;
        uint256 supply = pair.totalSupply(id);
        (uint128 rx, uint128 ry) = pair.getBin(id);
        b.amountX = uint256(rx) * b.shares / supply;
        b.amountY = uint256(ry) * b.shares / supply;
    }
}
