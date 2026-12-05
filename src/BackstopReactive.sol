// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "@reactive/base/AbstractReactive.sol";
import {ISystemContract} from "@reactive/interfaces/ISystemContract.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MorphoEvents} from "./IMorpho.sol";

/// @title BackstopReactive
/// @notice Runs on Reactive Network. Rebuilds every borrower's position in one Morpho Blue market
/// from the market's own events, re-runs Morpho's health check on every price tick and position
/// change, and requests a liquidation callback to the BackstopVault for each position that fails it.
contract BackstopReactive is AbstractReactive {
    uint256 private constant WAD = 1e18;
    uint256 private constant ORACLE_PRICE_SCALE = 1e36;
    uint256 private constant VIRTUAL_SHARES = 1e6;
    uint256 private constant VIRTUAL_ASSETS = 1;
    uint64 private constant CALLBACK_GAS = 1_000_000;
    /// @notice Reactive blocks to wait before re-requesting a liquidation that has not landed.
    uint256 public constant RETRY_BLOCKS = 20;
    uint256 public constant MAX_SCAN = 64;

    bytes32 private constant PRICE_SET = keccak256("PriceSet(uint256)");

    uint256 public immutable originChainId;
    address public immutable morpho;
    address public immutable oracle;
    address public immutable vault;
    bytes32 public immutable marketId;
    uint256 public immutable lltv;

    struct Position {
        uint128 collateral;
        uint128 borrowShares;
    }

    uint256 public price;
    uint256 public totalBorrowAssets;
    uint256 public totalBorrowShares;
    mapping(address => Position) public positions;
    mapping(address => uint256) public pendingSince;
    mapping(address => bool) public known;
    address[] public borrowers;

    event LiquidationRequested(address indexed borrower, uint256 originBlock, uint256 debt, uint256 maxDebt);
    event PriceSeen(uint256 price, uint256 originBlock);

    constructor(
        uint256 originChainId_,
        address morpho_,
        address oracle_,
        address vault_,
        bytes32 marketId_,
        uint256 lltv_
    ) payable {
        originChainId = originChainId_;
        morpho = morpho_;
        oracle = oracle_;
        vault = vault_;
        marketId = marketId_;
        lltv = lltv_;

        uint256 id = uint256(marketId_);
        bytes32[6] memory topics = [
            MorphoEvents.SUPPLY_COLLATERAL,
            MorphoEvents.WITHDRAW_COLLATERAL,
            MorphoEvents.BORROW,
            MorphoEvents.REPAY,
            MorphoEvents.LIQUIDATE,
            MorphoEvents.ACCRUE_INTEREST
        ];
        for (uint256 i; i < topics.length; ++i) {
            SYSTEM.subscribe(originChainId_, morpho_, uint256(topics[i]), id, REACTIVE_IGNORE, REACTIVE_IGNORE);
        }
        SYSTEM.subscribe(originChainId_, oracle_, uint256(PRICE_SET), REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function borrowerCount() external view returns (uint256) {
        return borrowers.length;
    }

    function react(LogRecord calldata log) external onlySystem {
        if (log.chainId != originChainId) return;
        bytes32 t0 = bytes32(log.topic0);

        if (log.contractAddress == oracle && t0 == PRICE_SET) {
            price = abi.decode(log.data, (uint256));
            emit PriceSeen(price, log.blockNumber);
            uint256 n = borrowers.length < MAX_SCAN ? borrowers.length : MAX_SCAN;
            for (uint256 i; i < n; ++i) {
                _check(borrowers[i], log.blockNumber);
            }
            return;
        }
        if (log.contractAddress != morpho || bytes32(log.topic1) != marketId) return;

        if (t0 == MorphoEvents.SUPPLY_COLLATERAL) {
            address onBehalf = address(uint160(log.topic3));
            uint256 assets = abi.decode(log.data, (uint256));
            _track(onBehalf);
            positions[onBehalf].collateral += uint128(assets);
        } else if (t0 == MorphoEvents.WITHDRAW_COLLATERAL) {
            address onBehalf = address(uint160(log.topic2));
            (, uint256 assets) = abi.decode(log.data, (address, uint256));
            positions[onBehalf].collateral -= uint128(assets);
            _check(onBehalf, log.blockNumber);
        } else if (t0 == MorphoEvents.BORROW) {
            address onBehalf = address(uint160(log.topic2));
            (, uint256 assets, uint256 shares) = abi.decode(log.data, (address, uint256, uint256));
            _track(onBehalf);
            positions[onBehalf].borrowShares += uint128(shares);
            totalBorrowAssets += assets;
            totalBorrowShares += shares;
            _check(onBehalf, log.blockNumber);
        } else if (t0 == MorphoEvents.REPAY) {
            address onBehalf = address(uint160(log.topic3));
            (uint256 assets, uint256 shares) = abi.decode(log.data, (uint256, uint256));
            positions[onBehalf].borrowShares -= uint128(shares);
            totalBorrowAssets = _zeroFloorSub(totalBorrowAssets, assets);
            totalBorrowShares -= shares;
        } else if (t0 == MorphoEvents.LIQUIDATE) {
            address borrower = address(uint160(log.topic3));
            (uint256 repaidAssets, uint256 repaidShares, uint256 seized, uint256 badDebtAssets, uint256 badDebtShares) =
                abi.decode(log.data, (uint256, uint256, uint256, uint256, uint256));
            Position storage p = positions[borrower];
            p.collateral -= uint128(seized);
            p.borrowShares -= uint128(repaidShares + badDebtShares);
            totalBorrowAssets = _zeroFloorSub(totalBorrowAssets, repaidAssets + badDebtAssets);
            totalBorrowShares -= repaidShares + badDebtShares;
            pendingSince[borrower] = 0;
            // A partial liquidation can leave the rest still unhealthy.
            _check(borrower, log.blockNumber);
        } else if (t0 == MorphoEvents.ACCRUE_INTEREST) {
            (, uint256 interest,) = abi.decode(log.data, (uint256, uint256, uint256));
            totalBorrowAssets += interest;
        }
    }

    /// @notice Debt and borrowing capacity exactly as Morpho Blue computes them (rounding against the borrower).
    function health(address borrower) public view returns (uint256 debt, uint256 maxDebt) {
        Position memory p = positions[borrower];
        debt = Math.mulDiv(p.borrowShares, totalBorrowAssets + VIRTUAL_ASSETS, totalBorrowShares + VIRTUAL_SHARES, Math.Rounding.Ceil);
        maxDebt = Math.mulDiv(Math.mulDiv(p.collateral, price, ORACLE_PRICE_SCALE), lltv, WAD);
    }

    function _check(address borrower, uint256 originBlock) internal {
        if (price == 0 || positions[borrower].borrowShares == 0) return;
        (uint256 debt, uint256 maxDebt) = health(borrower);
        if (maxDebt >= debt) return;
        uint256 since = pendingSince[borrower];
        if (since != 0 && block.number < since + RETRY_BLOCKS) return;
        pendingSince[borrower] = block.number;
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: originChainId,
                recipient: vault,
                gasLimit: CALLBACK_GAS,
                payload: abi.encodeWithSignature("liquidate(address,address,uint256)", address(0), borrower, originBlock)
            })
        );
        emit LiquidationRequested(borrower, originBlock, debt, maxDebt);
    }

    function _track(address user) internal {
        if (!known[user]) {
            known[user] = true;
            borrowers.push(user);
        }
    }

    function _zeroFloorSub(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a - b : 0;
    }
}
