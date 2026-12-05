// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

struct MarketParams {
    address loanToken;
    address collateralToken;
    address oracle;
    address irm;
    uint256 lltv;
}

interface IMorpho {
    function createMarket(MarketParams memory marketParams) external;
    function supply(MarketParams memory marketParams, uint256 assets, uint256 shares, address onBehalf, bytes memory data)
        external returns (uint256, uint256);
    function borrow(MarketParams memory marketParams, uint256 assets, uint256 shares, address onBehalf, address receiver)
        external returns (uint256, uint256);
    function repay(MarketParams memory marketParams, uint256 assets, uint256 shares, address onBehalf, bytes memory data)
        external returns (uint256, uint256);
    function supplyCollateral(MarketParams memory marketParams, uint256 assets, address onBehalf, bytes memory data) external;
    function withdrawCollateral(MarketParams memory marketParams, uint256 assets, address onBehalf, address receiver) external;
    function liquidate(MarketParams memory marketParams, address borrower, uint256 seizedAssets, uint256 repaidShares, bytes memory data)
        external returns (uint256, uint256);
    function accrueInterest(MarketParams memory marketParams) external;
    function position(bytes32 id, address user) external view returns (uint256 supplyShares, uint128 borrowShares, uint128 collateral);
    function market(bytes32 id) external view returns (
        uint128 totalSupplyAssets, uint128 totalSupplyShares, uint128 totalBorrowAssets, uint128 totalBorrowShares, uint128 lastUpdate, uint128 fee
    );
    function isIrmEnabled(address irm) external view returns (bool);
    function isLltvEnabled(uint256 lltv) external view returns (bool);
}

interface IOracle {
    function price() external view returns (uint256);
}

library MorphoEvents {
    bytes32 constant SUPPLY_COLLATERAL = keccak256("SupplyCollateral(bytes32,address,address,uint256)");
    bytes32 constant WITHDRAW_COLLATERAL = keccak256("WithdrawCollateral(bytes32,address,address,address,uint256)");
    bytes32 constant BORROW = keccak256("Borrow(bytes32,address,address,address,uint256,uint256)");
    bytes32 constant REPAY = keccak256("Repay(bytes32,address,address,uint256,uint256)");
    bytes32 constant LIQUIDATE = keccak256("Liquidate(bytes32,address,address,uint256,uint256,uint256,uint256,uint256)");
    bytes32 constant ACCRUE_INTEREST = keccak256("AccrueInterest(bytes32,uint256,uint256,uint256)");
}
