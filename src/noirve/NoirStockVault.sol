// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";

import {TimelockedExit} from "./TimelockedExit.sol";

/**
 * @title NoirStockVault
 * @notice Holds the stock tokens that $NOIR trading fees bring in. What it holds is simply its token
 *         balance, readable by anyone on a block explorer.
 *
 *  - It does nothing with the tokens: no swaps, no lending, no approvals.
 *  - It pays nobody. Holding $NOIR gives no right to what is in it.
 *  - The owner can take tokens out only after a public 30-day wait (see {TimelockedExit}). That door
 *    exists because stock tokens can be migrated or restricted by their issuer.
 *
 *  NOT AUDITED.
 */
contract NoirStockVault is TimelockedExit {
    constructor(address owner_) Ownable(owner_) TimelockedExit(30 days) {}
}
