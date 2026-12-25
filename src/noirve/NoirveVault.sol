// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {ILBFactory} from "src/interfaces/ILBFactory.sol";
import {ILBPair} from "src/interfaces/ILBPair.sol";
import {LiquidityConfigurations} from "src/libraries/math/LiquidityConfigurations.sol";

/**
 * @title NoirveVault
 * @notice Receives the protocol share of swap fees from NOIRVE pools and puts it back into the same
 *         pools as liquidity.
 *
 *  - It never swaps. Fees arrive as both tokens of a pair; token X goes into the bins above the price
 *    and token Y into the bins below. There is no market order to sandwich.
 *  - It pays nobody. It has no shares and no claim function, and holding $NOIR gives no right to it.
 *  - Anyone may call {collect}. Only the keeper or the owner may {compound} or {pull}, because the
 *    active bin of a thin pool can be pushed around inside one block.
 *  - Even the keeper can only {compound} while the price is within MAX_DRIFT bins of its own average
 *    over the last TWAP_WINDOW, read from the pair's oracle. No history, no compounding.
 *  - Tokens can only leave through {announceExit} followed by {executeExit} at least EXIT_DELAY later,
 *    so an exit is always visible on chain before it happens.
 *
 *  NOT AUDITED.
 */
contract NoirveVault is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    error NoirveVault__NotKeeper();
    error NoirveVault__UnknownPair();
    error NoirveVault__BadWidth();
    error NoirveVault__PriceMoved(uint24 activeId);
    error NoirveVault__NothingToAdd();
    error NoirveVault__NoPriceHistory();
    error NoirveVault__AlreadyStarted();
    error NoirveVault__FarFromAverage(uint24 activeId, uint24 averageId);
    error NoirveVault__ZeroAddress();
    error NoirveVault__NoSuchExit();
    error NoirveVault__TooEarly(uint256 readyAt);

    event KeeperSet(address indexed keeper);
    event Collected(ILBPair indexed pair, uint256 amountX, uint256 amountY);
    event Compounded(ILBPair indexed pair, uint24 activeId, uint24 width, uint256 amountX, uint256 amountY);
    event HistoryStarted(ILBPair indexed pair);
    event Pulled(ILBPair indexed pair, uint256 bins);
    event ExitAnnounced(uint256 indexed id, IERC20 token, address to, uint256 amount, uint256 readyAt);
    event ExitCancelled(uint256 indexed id);
    event ExitExecuted(uint256 indexed id, IERC20 token, address to, uint256 amount);

    struct Exit {
        IERC20 token;
        address to;
        uint256 amount;
        uint256 readyAt;
    }

    uint256 public constant EXIT_DELAY = 7 days;
    uint24 public constant MAX_WIDTH = 25;
    uint40 public constant TWAP_WINDOW = 10 minutes;
    uint24 public constant MAX_DRIFT = 5;
    /// @dev A sample covers at least two minutes, so ten always reach back past the window.
    uint16 public constant MIN_ORACLE_SIZE = 10;

    ILBFactory public immutable factory;
    address public keeper;
    uint256 public exitCount;
    mapping(uint256 id => Exit) public exits;
    mapping(ILBPair pair => uint256 timestamp) public historySince;

    modifier onlyKeeper() {
        if (msg.sender != keeper && msg.sender != owner()) revert NoirveVault__NotKeeper();
        _;
    }

    constructor(ILBFactory factory_, address owner_, address keeper_) Ownable(owner_) {
        if (address(factory_) == address(0)) revert NoirveVault__ZeroAddress();
        factory = factory_;
        keeper = keeper_;
        emit KeeperSet(keeper_);
    }

    // ---------------------------------------------------------------- fees in

    /// @notice Move a pool's accrued protocol fees into the vault. Anyone can call it.
    function collect(ILBPair pair) external nonReentrant {
        _collect(pair);
    }

    // ---------------------------------------------------------------- fees back to work

    /**
     * @notice Collect a pool's fees and add everything the vault holds of its two tokens, up to the
     *         given maximums, evenly over `width` bins either side of the price.
     * @param activeIdDesired The active bin the keeper saw off chain
     * @param idSlippage      How many bins it may have moved since
     */
    function compound(
        ILBPair pair,
        uint24 width,
        uint24 activeIdDesired,
        uint24 idSlippage,
        uint256 maxX,
        uint256 maxY
    ) external onlyKeeper nonReentrant {
        if (width == 0 || width > MAX_WIDTH) revert NoirveVault__BadWidth();
        _collect(pair);

        uint24 activeId = pair.getActiveId();
        uint24 moved = activeId > activeIdDesired ? activeId - activeIdDesired : activeIdDesired - activeId;
        if (moved > idSlippage) revert NoirveVault__PriceMoved(activeId);

        IERC20 tokenX = pair.getTokenX();
        IERC20 tokenY = pair.getTokenY();
        uint256 amountX = _min(tokenX.balanceOf(address(this)), maxX);
        uint256 amountY = _min(tokenY.balanceOf(address(this)), maxY);
        // Below `width` units a side would round to zero in every bin.
        if (amountX < width) amountX = 0;
        if (amountY < width) amountY = 0;
        if (amountX == 0 && amountY == 0) revert NoirveVault__NothingToAdd();

        uint24 average = averageId(pair);
        if ((activeId > average ? activeId - average : average - activeId) > MAX_DRIFT) {
            revert NoirveVault__FarFromAverage(activeId, average);
        }

        bytes32[] memory configs = _configs(activeId, width, amountX > 0, amountY > 0);

        if (amountX > 0) tokenX.safeTransfer(address(pair), amountX);
        if (amountY > 0) tokenY.safeTransfer(address(pair), amountY);
        pair.mint(address(this), configs, address(this)); // what is left over comes back here

        emit Compounded(pair, activeId, width, amountX, amountY);
    }

    /// @notice Take the vault's liquidity out of some bins, back into the vault, to place it again elsewhere.
    function pull(ILBPair pair, uint256[] calldata ids) external onlyKeeper nonReentrant {
        _check(pair);
        uint256[] memory amounts = new uint256[](ids.length);
        for (uint256 i; i < ids.length; ++i) {
            amounts[i] = pair.balanceOf(address(this), ids[i]);
        }
        pair.burn(address(this), address(this), ids, amounts);
        emit Pulled(pair, ids.length);
    }

    /**
     * @notice Start the vault's clock on a pair's price history, switching the pair's oracle on if needed.
     *         Anyone can call it, once per pair. {compound} works TWAP_WINDOW later.
     * @dev A freshly switched-on oracle fills the time before its first sample with the bin it saw first,
     *      so its own timestamps cannot be trusted for that period. Only time after this call is used.
     */
    function startHistory(ILBPair pair) external nonReentrant {
        _check(pair);
        if (historySince[pair] != 0) revert NoirveVault__AlreadyStarted();
        (, uint16 size,,,) = pair.getOracleParameters();
        if (size < MIN_ORACLE_SIZE) pair.increaseOracleLength(MIN_ORACLE_SIZE);
        historySince[pair] = block.timestamp;
        emit HistoryStarted(pair);
    }

    /// @notice The pair's time-weighted average active bin over the last TWAP_WINDOW.
    function averageId(ILBPair pair) public view returns (uint24) {
        uint256 since = historySince[pair];
        if (since == 0 || block.timestamp < since + TWAP_WINDOW) revert NoirveVault__NoPriceHistory();
        (uint64 then_,,) = pair.getOracleSampleAt(uint40(block.timestamp) - TWAP_WINDOW);
        (uint64 now_,,) = pair.getOracleSampleAt(uint40(block.timestamp));
        return uint24((now_ - then_) / TWAP_WINDOW);
    }

    // ---------------------------------------------------------------- the only way out

    function announceExit(IERC20 token, address to, uint256 amount) external onlyOwner returns (uint256 id) {
        if (to == address(0)) revert NoirveVault__ZeroAddress();
        id = exitCount++;
        uint256 readyAt = block.timestamp + EXIT_DELAY;
        exits[id] = Exit(token, to, amount, readyAt);
        emit ExitAnnounced(id, token, to, amount, readyAt);
    }

    function cancelExit(uint256 id) external onlyOwner {
        if (exits[id].readyAt == 0) revert NoirveVault__NoSuchExit();
        delete exits[id];
        emit ExitCancelled(id);
    }

    function executeExit(uint256 id) external onlyOwner nonReentrant {
        Exit memory e = exits[id];
        if (e.readyAt == 0) revert NoirveVault__NoSuchExit();
        if (block.timestamp < e.readyAt) revert NoirveVault__TooEarly(e.readyAt);
        delete exits[id];
        e.token.safeTransfer(e.to, e.amount);
        emit ExitExecuted(id, e.token, e.to, e.amount);
    }

    // ---------------------------------------------------------------- admin

    function setKeeper(address keeper_) external onlyOwner {
        keeper = keeper_;
        emit KeeperSet(keeper_);
    }

    // ---------------------------------------------------------------- internals

    /// @dev A pair is only trusted if the factory itself lists that exact address.
    function _check(ILBPair pair) internal view {
        ILBFactory.LBPairInformation memory info =
            factory.getLBPairInformation(pair.getTokenX(), pair.getTokenY(), pair.getBinStep());
        if (address(info.LBPair) != address(pair)) revert NoirveVault__UnknownPair();
    }

    function _collect(ILBPair pair) internal {
        _check(pair);
        IERC20 tokenX = pair.getTokenX();
        IERC20 tokenY = pair.getTokenY();
        uint256 x = tokenX.balanceOf(address(this));
        uint256 y = tokenY.balanceOf(address(this));
        pair.collectProtocolFees();
        emit Collected(pair, tokenX.balanceOf(address(this)) - x, tokenY.balanceOf(address(this)) - y);
    }

    /// @dev `width` bins above for X, `width` bins below for Y. The active bin is left alone: a deposit
    ///      there in the wrong ratio would pay the composition fee.
    function _configs(uint24 activeId, uint24 width, bool hasX, bool hasY)
        internal
        pure
        returns (bytes32[] memory configs)
    {
        configs = new bytes32[]((hasX ? width : 0) + (hasY ? width : 0));
        uint64 share = uint64(1e18 / uint256(width));
        uint256 n;
        for (uint24 i = 1; i <= width; ++i) {
            if (hasY) configs[n++] = LiquidityConfigurations.encodeParams(0, share, activeId - i);
            if (hasX) configs[n++] = LiquidityConfigurations.encodeParams(share, 0, activeId + i);
        }
    }

    function _min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }
}
