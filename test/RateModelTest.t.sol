// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseTest} from "./BaseTest.sol";

/// @title RateModelTest
/// @notice The borrow rate follows pool utilisation and each loan pays the rate that applied while it was open.
contract RateModelTest is BaseTest {
    /// @notice The rate curve: 4% to 12% up to 40% utilisation, 12% to 24% up to 80%, 24% to 48% up to 90%.
    function test_RateCurve_HasTheExpectedShape() public view {
        assertEq(pool.rateAtUtilizationBps(0), 400);
        assertEq(pool.rateAtUtilizationBps(1_000), 600);
        assertEq(pool.rateAtUtilizationBps(4_000), 1_200);
        assertEq(pool.rateAtUtilizationBps(6_000), 1_800);
        assertEq(pool.rateAtUtilizationBps(8_000), 2_400);
        assertEq(pool.rateAtUtilizationBps(8_500), 3_600);
        assertEq(pool.rateAtUtilizationBps(9_000), 4_800);
        assertEq(pool.rateAtUtilizationBps(10_000), 4_800);
    }

    /// @notice Borrowing pushes utilisation up and the live rate with it.
    function test_BorrowRate_RisesWithUtilization() public {
        _supply(lender, LIQUIDITY);
        assertEq(pool.borrowRateBps(), 400);
        _deposit(borrower, nmb, 100_000e18);
        _borrow(borrower, 10_000_000e18);
        assertEq(pool.utilizationBps(), 1_000);
        assertEq(pool.borrowRateBps(), 600);
        _borrow(borrower, 70_000_000e18);
        assertEq(pool.utilizationBps(), 8_000);
        assertEq(pool.borrowRateBps(), 2_400);
        _borrow(borrower, 10_000_000e18);
        assertEq(pool.utilizationBps(), 9_000);
        assertEq(pool.borrowRateBps(), 4_800);
    }

    /// @notice Repaying lowers utilisation and the rate again.
    function test_BorrowRate_FallsWhenLoansAreRepaid() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 100_000e18);
        _borrow(borrower, 80_000_000e18);
        assertEq(pool.borrowRateBps(), 2_400);
        _repayAll(borrower);
        assertEq(pool.borrowRateBps(), 400);
    }

    /// @notice A loan is charged each stretch of time at the rate in force then: 73 days at 6% on 10M, then 73 days at 48% on 90M.
    function test_Interest_FollowsTheRateThroughTime() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 100_000e18);
        _borrow(borrower, 10_000_000e18);
        _advanceTime(73 days);
        assertEq(pool.totalDebtOf(borrower), 10_120_000e18);
        _borrow(borrower, 80_000_000e18);
        assertEq(pool.borrowRateBps(), 4_800);
        assertEq(pool.totalDebtOf(borrower), 90_120_000e18);
        _advanceTime(73 days);
        assertEq(pool.totalDebtOf(borrower), 98_760_000e18);
    }

    /// @notice Unpaid interest still never moves the cTSH price, even at a high rate.
    function test_HighRate_UnpaidInterestDoesNotRaiseThePrice() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 100_000e18);
        _borrow(borrower, 90_000_000e18);
        _advanceTime(73 days);
        assertGt(pool.totalDebtOf(borrower), 90_000_000e18);
        assertEq(pool.exchangeRate(), 1e18);
    }
}
