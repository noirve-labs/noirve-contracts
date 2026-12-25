// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title TimelockedExit
 * @notice The only way tokens can be taken out of a NOIRVE vault: the owner announces the token, the
 *         amount and the receiver on chain, waits EXIT_DELAY, and only then can execute it.
 */
abstract contract TimelockedExit is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    error Exit__ZeroAddress();
    error Exit__NoSuchExit();
    error Exit__TooEarly(uint256 readyAt);

    event ExitAnnounced(uint256 indexed id, IERC20 token, address to, uint256 amount, uint256 readyAt);
    event ExitCancelled(uint256 indexed id);
    event ExitExecuted(uint256 indexed id, IERC20 token, address to, uint256 amount);

    struct Exit {
        IERC20 token;
        address to;
        uint256 amount;
        uint256 readyAt;
    }

    uint256 public immutable EXIT_DELAY;
    uint256 public exitCount;
    mapping(uint256 id => Exit) public exits;

    constructor(uint256 delay) {
        EXIT_DELAY = delay;
    }

    function announceExit(IERC20 token, address to, uint256 amount) external onlyOwner returns (uint256 id) {
        if (to == address(0)) revert Exit__ZeroAddress();
        id = exitCount++;
        uint256 readyAt = block.timestamp + EXIT_DELAY;
        exits[id] = Exit(token, to, amount, readyAt);
        emit ExitAnnounced(id, token, to, amount, readyAt);
    }

    function cancelExit(uint256 id) external onlyOwner {
        if (exits[id].readyAt == 0) revert Exit__NoSuchExit();
        delete exits[id];
        emit ExitCancelled(id);
    }

    function executeExit(uint256 id) external onlyOwner nonReentrant {
        Exit memory e = exits[id];
        if (e.readyAt == 0) revert Exit__NoSuchExit();
        if (block.timestamp < e.readyAt) revert Exit__TooEarly(e.readyAt);
        delete exits[id];
        e.token.safeTransfer(e.to, e.amount);
        emit ExitExecuted(id, e.token, e.to, e.amount);
    }
}
