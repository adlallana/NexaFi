// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {BaseTest} from "./BaseTest.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {LendingPool} from "../src/LendingPool.sol";
import {CollateralManager} from "../src/CollateralManager.sol";
import {PriceOracle} from "../src/PriceOracle.sol";

/// @notice Random sequence of user actions used by the invariant test. Calls that revert are simply dropped.
contract PoolHandler is Test {
    LendingPool internal pool;
    CollateralManager internal cm;
    PriceOracle internal oracle;
    MockERC20 internal ntzs;
    MockERC20 internal crdb;
    MockERC20 internal nmb;
    address internal admin;
    address[] internal actors;
    uint256 internal clock;

    /// @notice Set once any action lowers the cTSH price (only a bad-debt write-off can).
    bool public priceEverDropped;

    constructor(
        LendingPool p,
        CollateralManager c,
        PriceOracle o,
        MockERC20 n,
        MockERC20 cr,
        MockERC20 nm,
        address adminAddr,
        address[] memory who,
        uint256 startTime
    ) {
        pool = p;
        cm = c;
        oracle = o;
        ntzs = n;
        crdb = cr;
        nmb = nm;
        admin = adminAddr;
        actors = who;
        clock = startTime;
    }

    function actorsLength() external view returns (uint256) {
        return actors.length;
    }

    function actorAt(uint256 i) external view returns (address) {
        return actors[i];
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function _token(uint256 seed) internal view returns (MockERC20) {
        return seed % 2 == 0 ? crdb : nmb;
    }

    function supply(uint256 seed, uint256 amount) external {
        address a = _actor(seed);
        amount = bound(amount, 1e18, 50_000_000e18);
        vm.startPrank(a);
        ntzs.approve(address(pool), amount);
        pool.supply(amount);
        vm.stopPrank();
    }

    function withdraw(uint256 seed, uint256 amount) external {
        address a = _actor(seed);
        uint256 held = MockERC20(address(pool.ctsh())).balanceOf(a);
        if (held == 0) return;
        amount = bound(amount, 1, held);
        vm.startPrank(a);
        MockERC20(address(pool.ctsh())).approve(address(pool), amount);
        pool.withdraw(amount);
        vm.stopPrank();
    }

    function deposit(uint256 seed, uint256 tokenSeed, uint256 amount) external {
        address a = _actor(seed);
        MockERC20 t = _token(tokenSeed);
        amount = bound(amount, 1e18, 20_000e18);
        vm.startPrank(a);
        t.approve(address(cm), amount);
        pool.depositCollateral(address(t), amount);
        vm.stopPrank();
    }

    function withdrawCollateral(uint256 seed, uint256 tokenSeed, uint256 amount) external {
        address a = _actor(seed);
        MockERC20 t = _token(tokenSeed);
        uint256 held = cm.collateralBalances(a, address(t));
        if (held == 0) return;
        amount = bound(amount, 1, held);
        vm.prank(a);
        pool.withdrawCollateral(address(t), amount);
    }

    function borrow(uint256 seed, uint256 amount) external {
        address a = _actor(seed);
        amount = bound(amount, 1e18, 5_000_000e18);
        vm.prank(a);
        pool.borrow(amount);
    }

    function repay(uint256 seed, uint256 amount) external {
        address a = _actor(seed);
        uint256 debt = pool.totalDebtOf(a);
        if (debt == 0) return;
        amount = bound(amount, 1, debt);
        vm.startPrank(a);
        ntzs.approve(address(pool), amount);
        pool.repay(amount);
        vm.stopPrank();
    }

    function repayAll(uint256 seed) external {
        address a = _actor(seed);
        if (pool.totalDebtOf(a) == 0) return;
        vm.startPrank(a);
        ntzs.approve(address(pool), type(uint256).max);
        pool.repayAll();
        vm.stopPrank();
    }

    function liquidate(uint256 seed, uint256 debtorSeed, uint256 tokenSeed, uint256 amount) external {
        address a = _actor(seed);
        address debtor = _actor(debtorSeed);
        uint256 debt = pool.totalDebtOf(debtor);
        if (debt == 0) return;
        uint256 minRepay = debt / 2 == 0 ? debt : debt / 2;
        amount = bound(amount, minRepay, debt > 20_000_000e18 ? debt : 20_000_000e18);
        uint256 rateBefore = pool.exchangeRate();
        vm.startPrank(a);
        ntzs.approve(address(pool), amount);
        pool.liquidate(debtor, address(_token(tokenSeed)), amount);
        vm.stopPrank();
        if (pool.exchangeRate() < rateBefore) priceEverDropped = true;
    }

    /// @notice Admin moves a price by -40% to +40% and resumes it straight away if it froze.
    function movePrice(uint256 tokenSeed, uint256 factorBps) external {
        MockERC20 t = _token(tokenSeed);
        uint256 current = oracle.priceInNtzs(address(t));
        uint256 next = current * bound(factorBps, 6_000, 14_000) / 10_000;
        if (next < 1e18 || next > 100_000e18) return;
        vm.startPrank(admin);
        oracle.setPrice(address(t), next);
        if (oracle.frozen(address(t))) oracle.resume(address(t));
        vm.stopPrank();
    }

    function warp(uint256 secondsToAdvance) external {
        clock += bound(secondsToAdvance, 1, 30 days);
        vm.warp(clock);
    }
}

/// @title InvariantTest
/// @notice Properties that must hold after any sequence of lender, borrower, liquidator and admin actions.
contract InvariantTest is BaseTest {
    PoolHandler internal handler;

    function setUp() public override {
        super.setUp();
        address[] memory who = new address[](5);
        who[0] = lender;
        who[1] = secondLender;
        who[2] = borrower;
        who[3] = stranger;
        who[4] = liquidator;
        vm.startPrank(admin);
        for (uint256 i; i < who.length; i++) {
            crdb.mint(who[i], STARTING_COLLATERAL);
            nmb.mint(who[i], STARTING_COLLATERAL);
        }
        vm.stopPrank();
        handler = new PoolHandler(pool, collateralManager, oracle, ntzs, crdb, nmb, admin, who, block.timestamp);
        targetContract(address(handler));
    }

    /// @notice No nTZS reaches the pool except through supply, repay and liquidate, so the internal counter equals the real balance.
    function invariant_TrackedCashEqualsTokenBalance() public view {
        assertEq(pool.trackedCash(), ntzs.balanceOf(address(pool)));
    }

    /// @notice Principal lent out equals the sum of every loan's principal.
    function invariant_BorrowedPrincipalEqualsSumOfLoans() public view {
        uint256 sum;
        for (uint256 i; i < handler.actorsLength(); i++) {
            (uint256 principal,,) = pool.loans(handler.actorAt(i));
            sum += principal;
        }
        assertEq(pool.totalBorrowedPrincipal(), sum);
    }

    /// @notice The collateral contract holds exactly what borrowers have recorded plus the collateral set aside for insurance.
    function invariant_CollateralHeldEqualsRecordedBalances() public view {
        uint256 crdbSum;
        uint256 nmbSum;
        for (uint256 i; i < handler.actorsLength(); i++) {
            crdbSum += collateralManager.collateralBalances(handler.actorAt(i), address(crdb));
            nmbSum += collateralManager.collateralBalances(handler.actorAt(i), address(nmb));
        }
        assertEq(
            crdb.balanceOf(address(collateralManager)), crdbSum + collateralManager.insuranceCollateral(address(crdb))
        );
        assertEq(
            nmb.balanceOf(address(collateralManager)), nmbSum + collateralManager.insuranceCollateral(address(nmb))
        );
    }

    /// @notice Protocol money (upfront fees, reserve, insurance) never exceeds the pool's cash, so lendable cash cannot underflow.
    function invariant_ProtocolFundsBackedByCash() public view {
        assertLe(pool.protocolHeld(), pool.trackedCash());
    }

    /// @notice Protocol revenue is exactly upfront fees plus the reserve.
    function invariant_RevenueIsFeesPlusReserve() public view {
        assertEq(pool.protocolRevenue(), pool.upfrontFeesCollected() + pool.reserveBalance());
    }

    /// @notice Until a bad-debt write-off happens, the cTSH price never falls below its 1.0 start (allowing a few wei of rounding).
    function invariant_PriceDoesNotFallWithoutWriteOff() public view {
        if (handler.priceEverDropped()) return;
        if (ctsh.totalSupply() == 0) return;
        assertGe(pool.exchangeRate() + 1e9, 1e18);
    }
}
