// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseTest} from "./BaseTest.sol";

/// @title RateModelTest
/// @notice The borrow rate follows pool utilisation and each loan pays the rate that applied while it was open.
contract RateModelTest is BaseTest {
    /// @notice Gives `who` `amount` tNMB and locks it as collateral (the borrower already holds some from setUp).
    function _fundCollateral(address who, uint256 amount) internal {
        if (nmb.balanceOf(who) < amount) {
            vm.prank(admin);
            nmb.mint(who, amount);
        }
        _deposit(who, nmb, amount);
    }

    /// @notice The rate curve: 7% to 15% up to 80% utilisation, 15% to 20% up to 85%, 20% to 30% up to 90%.
    function test_RateCurve_HasTheExpectedShape() public view {
        assertEq(pool.rateAtUtilizationBps(0), 700);
        assertEq(pool.rateAtUtilizationBps(1_000), 800);
        assertEq(pool.rateAtUtilizationBps(2_000), 900);
        assertEq(pool.rateAtUtilizationBps(4_000), 1_100);
        assertEq(pool.rateAtUtilizationBps(6_000), 1_300);
        assertEq(pool.rateAtUtilizationBps(8_000), 1_500);
        assertEq(pool.rateAtUtilizationBps(8_500), 2_000);
        assertEq(pool.rateAtUtilizationBps(9_000), 3_000);
        assertEq(pool.rateAtUtilizationBps(10_000), 3_000);
    }

    /// @notice Borrowing pushes utilisation up and the live rate with it.
    function test_BorrowRate_RisesWithUtilization() public {
        _supply(lender, LIQUIDITY);
        assertEq(pool.borrowRateBps(), 700);
        _fundCollateral(borrower, 100_000e18);
        _fundCollateral(stranger, 100_000e18);
        _fundCollateral(liquidator, 100_000e18);
        _borrow(borrower, 10_000_000e18);
        assertEq(pool.utilizationBps(), 1_000);
        assertEq(pool.borrowRateBps(), 800);
        _borrow(stranger, 70_000_000e18);
        assertEq(pool.utilizationBps(), 8_000);
        assertEq(pool.borrowRateBps(), 1_500);
        _borrow(liquidator, 10_000_000e18);
        assertEq(pool.utilizationBps(), 9_000);
        assertEq(pool.borrowRateBps(), 3_000);
    }

    /// @notice Repaying lowers utilisation and the rate again.
    function test_BorrowRate_FallsWhenLoansAreRepaid() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 100_000e18);
        _borrow(borrower, 80_000_000e18);
        assertEq(pool.borrowRateBps(), 1_500);
        _repayAll(borrower);
        assertEq(pool.borrowRateBps(), 700);
    }

    /// @notice A loan is charged each stretch of time at the rate in force then: 73 days at 8%, then 73 days at 30% once another borrower takes 80M and pushes utilisation to 90%.
    function test_Interest_FollowsTheRateThroughTime() public {
        _supply(lender, LIQUIDITY);
        _fundCollateral(borrower, 100_000e18);
        _fundCollateral(stranger, 100_000e18);
        _borrow(borrower, 10_000_000e18);
        _advanceTime(73 days);
        assertEq(pool.totalDebtOf(borrower), 10_160_000e18);
        _borrow(stranger, 80_000_000e18);
        assertEq(pool.borrowRateBps(), 3_000);
        assertEq(pool.totalDebtOf(borrower), 10_160_000e18);
        _advanceTime(73 days);
        assertEq(pool.totalDebtOf(borrower), 10_760_000e18);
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
