// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AbstractCallback} from "@reactive/base/AbstractCallback.sol";
import {IPayable} from "@reactive/interfaces/IPayable.sol";
import {IMorpho, IOracle, MarketParams} from "./IMorpho.sol";

/// @title BackstopVault
/// @notice Pooled liquidator for one Morpho Blue market. Lenders deposit the loan token; a reactive
/// contract on Reactive Network watches the market and calls `liquidate` the moment a position
/// turns unhealthy. Seized collateral (principal plus Morpho's liquidation incentive) stays in the
/// pool and is shared pro rata. Morpho re-checks health on every call, so the trigger path can only
/// ever liquidate positions Morpho itself considers liquidatable.
contract BackstopVault is AbstractCallback {
    using SafeERC20 for IERC20;

    uint256 private constant ORACLE_PRICE_SCALE = 1e36;

    IMorpho public immutable morpho;
    IERC20 public immutable loanToken;
    IERC20 public immutable collateralToken;
    IOracle public immutable oracle;
    bytes32 public immutable marketId;
    address public immutable irm;
    uint256 public immutable lltv;

    uint256 public totalShares;
    mapping(address => uint256) public sharesOf;

    event Deposit(address indexed owner, uint256 assets, uint256 shares);
    event Withdraw(address indexed owner, uint256 shares, uint256 loanOut, uint256 collateralOut);
    /// @param originBlock Base block of the event that made the position unhealthy, for latency measurement.
    event Backstopped(address indexed borrower, uint256 repaidAssets, uint256 seizedAssets, uint256 originBlock);
    event Skipped(address indexed borrower, uint256 originBlock, bytes reason);

    constructor(
        IMorpho morpho_,
        MarketParams memory params,
        address callbackProxy,
        address reactiveContract
    ) payable AbstractCallback(IPayable(payable(callbackProxy)), reactiveContract) {
        morpho = morpho_;
        loanToken = IERC20(params.loanToken);
        collateralToken = IERC20(params.collateralToken);
        oracle = IOracle(params.oracle);
        irm = params.irm;
        lltv = params.lltv;
        marketId = keccak256(abi.encode(params));
        IERC20(params.loanToken).forceApprove(address(morpho_), type(uint256).max);
    }

    function marketParams() public view returns (MarketParams memory) {
        return MarketParams(address(loanToken), address(collateralToken), address(oracle), irm, lltv);
    }

    /// @notice Pool value in loan-token units, collateral marked at the market's own oracle.
    function totalAssets() public view returns (uint256) {
        return loanToken.balanceOf(address(this))
            + Math.mulDiv(collateralToken.balanceOf(address(this)), oracle.price(), ORACLE_PRICE_SCALE);
    }

    function deposit(uint256 assets) external returns (uint256 shares) {
        uint256 ta = totalAssets();
        shares = totalShares == 0 ? assets : Math.mulDiv(assets, totalShares, ta);
        require(shares > 0, "zero shares");
        loanToken.safeTransferFrom(msg.sender, address(this), assets);
        totalShares += shares;
        sharesOf[msg.sender] += shares;
        emit Deposit(msg.sender, assets, shares);
    }

    /// @notice Withdraws a pro-rata slice of both the loan token and any seized collateral.
    function withdraw(uint256 shares) external returns (uint256 loanOut, uint256 collateralOut) {
        require(shares > 0 && shares <= sharesOf[msg.sender], "shares");
        loanOut = Math.mulDiv(loanToken.balanceOf(address(this)), shares, totalShares);
        collateralOut = Math.mulDiv(collateralToken.balanceOf(address(this)), shares, totalShares);
        sharesOf[msg.sender] -= shares;
        totalShares -= shares;
        loanToken.safeTransfer(msg.sender, loanOut);
        collateralToken.safeTransfer(msg.sender, collateralOut);
        emit Withdraw(msg.sender, shares, loanOut, collateralOut);
    }

    /// @notice Callback entry. The proxy overwrites the first argument with the reactive contract's address.
    function liquidate(address sender, address borrower, uint256 originBlock)
        external
        onlyServiceProvider
        onlyCallbackSender(sender)
    {
        (, uint128 borrowShares, uint128 collateral) = morpho.position(marketId, borrower);
        if (borrowShares == 0) {
            emit Skipped(borrower, originBlock, "no debt");
            return;
        }
        MarketParams memory params = marketParams();
        // Repay the whole debt; if the incentive would need more collateral than exists (deep
        // underwater), seize all collateral instead and let Morpho realize the bad debt.
        try morpho.liquidate(params, borrower, 0, borrowShares, "") returns (uint256 seized, uint256 repaid) {
            emit Backstopped(borrower, repaid, seized, originBlock);
        } catch {
            try morpho.liquidate(params, borrower, collateral, 0, "") returns (uint256 seized, uint256 repaid) {
                emit Backstopped(borrower, repaid, seized, originBlock);
            } catch (bytes memory reason) {
                emit Skipped(borrower, originBlock, reason);
            }
        }
    }
}
