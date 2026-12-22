// SPDX-License-Identifier: MIT
// NOIRVE fee presets for Liquidity Book v2.2 (original LB code by LFJ / Trader Joe, MIT).

pragma solidity ^0.8.20;

/**
 * @title NoirvePresets
 * @notice The 12 bin-step presets NOIRVE ships with.
 * Differences from the stock LFJ config:
 *  - every preset is OPEN (anyone can create a pool on any bin step)
 *  - protocol share is 5% of the swap fee on every preset (95% goes to LPs)
 *  - adds bin steps 80 and 125
 * Base fee = baseFactor * binStep / 1e8 (e.g. binStep 10, baseFactor 10_000 -> 0.10%).
 * Every preset keeps base fee + max variable fee under the 10% LB hard cap.
 */
library NoirvePresets {
    uint16 internal constant PROTOCOL_SHARE = 500; // 5% of the fee, in basis points

    struct Preset {
        uint16 binStep;
        uint16 baseFactor;
        uint16 filterPeriod;
        uint16 decayPeriod;
        uint16 reductionFactor;
        uint24 variableFeeControl;
        uint16 protocolShare;
        uint24 maxVolatilityAccumulator;
        bool isOpen;
    }

    function binSteps() internal pure returns (uint16[12] memory) {
        return [uint16(1), 2, 5, 10, 15, 20, 25, 50, 80, 100, 125, 200];
    }

    function get(uint16 binStep) internal pure returns (Preset memory p) {
        p.binStep = binStep;
        p.protocolShare = PROTOCOL_SHARE;
        p.isOpen = true;
        p.reductionFactor = 5_000;
        p.filterPeriod = 30;
        p.decayPeriod = 600;
        p.maxVolatilityAccumulator = 350_000;

        if (binStep == 1) {
            // 0.02%
            (p.baseFactor, p.variableFeeControl, p.maxVolatilityAccumulator) = (20_000, 2_000_000, 100_000);
            (p.filterPeriod, p.decayPeriod) = (10, 120);
        } else if (binStep == 2) {
            // 0.03%
            (p.baseFactor, p.variableFeeControl, p.maxVolatilityAccumulator) = (15_000, 500_000, 250_000);
            (p.filterPeriod, p.decayPeriod) = (10, 120);
        } else if (binStep == 5) {
            // 0.04%
            (p.baseFactor, p.variableFeeControl, p.maxVolatilityAccumulator) = (8_000, 120_000, 300_000);
        } else if (binStep == 10) {
            // 0.10%
            (p.baseFactor, p.variableFeeControl) = (10_000, 40_000);
        } else if (binStep == 15) {
            // 0.15%
            (p.baseFactor, p.variableFeeControl) = (10_000, 30_000);
        } else if (binStep == 20) {
            // 0.20%
            (p.baseFactor, p.variableFeeControl) = (10_000, 20_000);
        } else if (binStep == 25) {
            // 0.25%
            (p.baseFactor, p.variableFeeControl) = (10_000, 15_000);
        } else if (binStep == 50) {
            // 0.40%
            (p.baseFactor, p.variableFeeControl) = (8_000, 7_500);
        } else if (binStep == 80) {
            // 0.64%  (NOIRVE addition)
            (p.baseFactor, p.variableFeeControl) = (8_000, 5_000);
        } else if (binStep == 100) {
            // 0.80%
            (p.baseFactor, p.variableFeeControl) = (8_000, 4_000);
        } else if (binStep == 125) {
            // 1.14%  (NOIRVE addition)
            (p.baseFactor, p.variableFeeControl) = (9_120, 3_200);
        } else if (binStep == 200) {
            // 2.50%
            (p.baseFactor, p.variableFeeControl) = (12_500, 1_500);
        } else {
            revert("NoirvePresets: unknown bin step");
        }
    }
}
