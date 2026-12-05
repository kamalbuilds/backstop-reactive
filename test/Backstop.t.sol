// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test, Vm} from "forge-std/Test.sol";
import {IReactive} from "@reactive/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/interfaces/ISystemContract.sol";
import {IMorpho, MarketParams} from "../src/IMorpho.sol";
import {PushOracle} from "../src/PushOracle.sol";
import {TestToken} from "../src/TestToken.sol";
import {BackstopVault} from "../src/BackstopVault.sol";
import {BackstopReactive} from "../src/BackstopReactive.sol";

/// Stands in for Reactive Network's system contract inside the test VM: records subscriptions and
/// callback requests so the test can deliver logs and execute callbacks the way the network does.
contract SystemRecorder {
    uint256 public subscriptions;
    ISystemContract.CallbackConfiguration_V_1_0[] internal requests;

    function subscribe(uint256, address, uint256, uint256, uint256, uint256) external { subscriptions++; }
    function requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0 memory c) external { requests.push(c); }
    function requestCount() external view returns (uint256) { return requests.length; }
    function request(uint256 i) external view returns (ISystemContract.CallbackConfiguration_V_1_0 memory) { return requests[i]; }
    function debt(address) external pure returns (uint256) { return 0; }
}

contract BackstopTest is Test {
    IMorpho constant MORPHO = IMorpho(0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb);
    address constant IRM = 0x46415998764C29aB2a25CbeA6254146D50D22687;
    address constant CALLBACK_PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 constant BASE_SEPOLIA = 84532;

    TestToken usd;
    TestToken weth;
    PushOracle oracle;
    MarketParams params;
    bytes32 id;
    BackstopVault vault;
    BackstopReactive rx;
    SystemRecorder sys;

    address lender = makeAddr("lender");
    address borrower = makeAddr("borrower");
    address backer = makeAddr("backer");

    function setUp() public {
        vm.createSelectFork("base_sepolia");
        usd = new TestToken("Test USD", "tUSD");
        weth = new TestToken("Test WETH", "tWETH");
        oracle = new PushOracle(3000e36);

        uint256 lltv = 0.86e18;
        require(MORPHO.isLltvEnabled(lltv) && MORPHO.isIrmEnabled(IRM), "lltv/irm");
        params = MarketParams(address(usd), address(weth), address(oracle), IRM, lltv);
        id = keccak256(abi.encode(params));
        MORPHO.createMarket(params);

        SystemRecorder impl = new SystemRecorder();
        vm.etch(SYSTEM, address(impl).code);
        sys = SystemRecorder(SYSTEM);

        address rxAddr = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
        vault = new BackstopVault(MORPHO, params, CALLBACK_PROXY, rxAddr);
        rx = new BackstopReactive(BASE_SEPOLIA, address(MORPHO), address(oracle), address(vault), id, lltv);
        assertEq(address(rx), rxAddr);
        assertEq(sys.subscriptions(), 7);

        usd.mint(lender, 100_000e18);
        vm.startPrank(lender);
        usd.approve(address(MORPHO), type(uint256).max);
        MORPHO.supply(params, 100_000e18, 0, lender, "");
        vm.stopPrank();

        usd.mint(backer, 50_000e18);
        vm.startPrank(backer);
        usd.approve(address(vault), type(uint256).max);
        vault.deposit(50_000e18);
        vm.stopPrank();
    }

    function _deliver(Vm.Log[] memory logs) internal {
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            uint256[4] memory t;
            for (uint256 j; j < l.topics.length; ++j) t[j] = uint256(l.topics[j]);
            IReactive.LogRecord memory r = IReactive.LogRecord({
                chainId: BASE_SEPOLIA, contractAddress: l.emitter, topic0: t[0], topic1: t[1], topic2: t[2], topic3: t[3],
                data: l.data, blockNumber: block.number, opCode: l.topics.length, blockHash: 0, txHash: 0, logIndex: i
            });
            vm.prank(SYSTEM);
            rx.react(r);
        }
    }

    function _execute(uint256 i) internal {
        ISystemContract.CallbackConfiguration_V_1_0 memory c = sys.request(i);
        assertEq(c.recipient, address(vault));
        assertEq(c.chainId, BASE_SEPOLIA);
        bytes memory payload = c.payload;
        // The callback proxy overwrites the first argument with the requesting reactive contract.
        address sender = address(rx);
        assembly { mstore(add(payload, 36), sender) }
        vm.prank(CALLBACK_PROXY);
        (bool ok, bytes memory ret) = c.recipient.call{gas: c.gasLimit}(payload);
        assertTrue(ok, string(ret));
    }

    function _openPosition(uint256 collateral, uint256 borrowAmt) internal {
        weth.mint(borrower, collateral);
        vm.startPrank(borrower);
        weth.approve(address(MORPHO), type(uint256).max);
        MORPHO.supplyCollateral(params, collateral, borrower, "");
        MORPHO.borrow(params, borrowAmt, 0, borrower, borrower);
        vm.stopPrank();
    }

    function test_shadowLedgerMatchesMorphoAndLiquidatesOnCrash() public {
        vm.recordLogs();
        oracle.setPrice(3000e36);
        _openPosition(10e18, 25_000e18); // max at 3000: 25,800
        vm.warp(block.timestamp + 1 days);
        MORPHO.accrueInterest(params);
        _deliver(vm.getRecordedLogs());

        (, uint128 bs, uint128 col) = MORPHO.position(id, borrower);
        (uint128 c, uint128 s) = rx.positions(borrower);
        assertEq(s, bs, "shadow borrow shares");
        assertEq(c, col, "shadow collateral");
        (,, uint128 tba, uint128 tbs,,) = MORPHO.market(id);
        assertEq(rx.totalBorrowAssets(), tba, "shadow total borrow assets");
        assertEq(rx.totalBorrowShares(), tbs, "shadow total borrow shares");
        assertEq(sys.requestCount(), 0, "healthy position must not trigger");

        vm.recordLogs();
        oracle.setPrice(2800e36); // max 24,080 < ~25,000 debt
        _deliver(vm.getRecordedLogs());
        assertEq(sys.requestCount(), 1, "crash must trigger exactly one liquidation");

        uint256 wethBefore = weth.balanceOf(address(vault));
        vm.recordLogs();
        _execute(0);
        (, bs,) = MORPHO.position(id, borrower);
        assertEq(bs, 0, "debt cleared on Morpho");
        assertGt(weth.balanceOf(address(vault)), wethBefore, "vault seized collateral");
        // Seized collateral is worth more than the debt repaid: the liquidation incentive.
        assertGt(vault.totalAssets(), 50_000e18, "pool earned the incentive");

        _deliver(vm.getRecordedLogs());
        (, s) = rx.positions(borrower);
        assertEq(s, 0, "shadow ledger saw the liquidation");
        assertEq(rx.pendingSince(borrower), 0);
    }

    function test_noDuplicateRequestWhilePending() public {
        vm.recordLogs();
        _openPosition(10e18, 25_000e18);
        oracle.setPrice(2800e36);
        oracle.setPrice(2700e36);
        _deliver(vm.getRecordedLogs());
        assertEq(sys.requestCount(), 1);
    }

    function test_rejectsForeignCallbackSender() public {
        _openPosition(10e18, 25_000e18);
        oracle.setPrice(2800e36);
        vm.prank(CALLBACK_PROXY);
        vm.expectRevert();
        vault.liquidate(makeAddr("other reactive"), borrower, 1);

        vm.expectRevert();
        vault.liquidate(address(rx), borrower, 1); // not the proxy
    }

    /// Morpho docs: positions can stay unliquidated (dust, underwater) and their bad debt keeps
    /// accruing as paper interest. Backstop liquidates them anyway and forces realization.
    function test_underwaterPositionRealizesBadDebt() public {
        vm.recordLogs();
        _openPosition(10e18, 25_000e18);
        oracle.setPrice(2000e36); // collateral worth 20,000 < 25,000 debt: no profitable liquidation exists
        _deliver(vm.getRecordedLogs());
        assertEq(sys.requestCount(), 1);
        vm.recordLogs();
        _execute(0);
        (, uint128 bs, uint128 col) = MORPHO.position(id, borrower);
        assertEq(col, 0, "all collateral seized");
        assertEq(bs, 0, "residual debt realized as bad debt, not left to compound");
        _deliver(vm.getRecordedLogs());
        (, uint128 s) = rx.positions(borrower);
        assertEq(s, 0);
        (,, uint128 tba, uint128 tbs,,) = MORPHO.market(id);
        assertEq(rx.totalBorrowAssets(), tba);
        assertEq(rx.totalBorrowShares(), tbs);
    }

    function test_dustPositionIsStillLiquidated() public {
        vm.recordLogs();
        _openPosition(0.0001e18, 0.25e18); // $0.30 collateral, $0.25 debt: below any bot's gas threshold
        oracle.setPrice(2800e36);
        _deliver(vm.getRecordedLogs());
        assertEq(sys.requestCount(), 1);
        _execute(0);
        (, uint128 bs,) = MORPHO.position(id, borrower);
        assertEq(bs, 0, "dust cleared");
    }

    function test_healthyPositionIsNeverSeized() public {
        _openPosition(10e18, 20_000e18);
        vm.prank(CALLBACK_PROXY);
        vault.liquidate(address(rx), borrower, 1);
        (, uint128 bs,) = MORPHO.position(id, borrower);
        assertGt(bs, 0, "Morpho refused: position healthy");
    }
}
