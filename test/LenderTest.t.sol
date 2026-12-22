// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseTest} from "./BaseTest.sol";

/// @title LenderTest
/// @notice Lender-side scenarios: supply, simple withdrawal, pool liquidity and earned interest.
contract LenderTest is BaseTest {
    /// @notice The first supply mints cTSH 1:1 and records the supplied balance.
    function test_Supply_MintsReceiptTokensAtTheStartingPrice() public {
        _supply(lender, 1_000e18);
        assertEq(ctsh.balanceOf(lender), 1_000e18);
        assertEq(pool.exchangeRate(), 1e18);
        assertEq(pool.suppliedBalanceOf(lender), 1_000e18);
        assertEq(pool.suppliedPrincipal(lender), 1_000e18);
        assertEq(pool.totalPoolAssets(), 1_000e18);
        assertEq(pool.availableCash(), 1_000e18);
        assertEq(pool.earnedInterestOf(lender), 0);
    }

    /// @notice Supplying zero is rejected.
    function test_Supply_RevertsOnZeroAmount() public {
        vm.expectRevert(bytes("BAD_SUPPLY"));
        vm.prank(lender);
        pool.supply(0);
    }

    /// @notice A withdrawal with enough idle cash pays out immediately and burns the cTSH.
    function test_Withdraw_PaysInstantlyWhenLiquidityIsAvailable() public {
        _supply(lender, 1_000e18);
        uint256 balanceBefore = ntzs.balanceOf(lender);
        _withdraw(lender, 400e18);
        assertEq(ntzs.balanceOf(lender) - balanceBefore, 400e18);
        assertEq(ctsh.balanceOf(lender), 600e18);
        assertEq(pool.suppliedPrincipal(lender), 600e18);
        assertEq(pool.availableCash(), 600e18);
    }

    /// @notice A lender cannot burn more cTSH than they hold.
    function test_Withdraw_RevertsAboveTheHeldBalance() public {
        _supply(lender, 1_000e18);
        vm.startPrank(lender);
        ctsh.approve(address(pool), 2_000e18);
        vm.expectRevert(bytes("BAD_AMOUNT"));
        pool.withdraw(1_000e18 + 1);
        vm.stopPrank();
    }

    /// @notice While cash is lent out, a withdrawal that needs more than the idle cash reverts.
    function test_Withdraw_RevertsWhenLiquidityIsLentOut() public {
        _openShareLoan();
        vm.startPrank(lender);
        ctsh.approve(address(pool), LIQUIDITY);
        vm.expectRevert(bytes("INSUFFICIENT_LIQUIDITY"));
        pool.withdraw(LIQUIDITY);
        vm.stopPrank();
    }

    /// @notice Starting a loan creates debt, not lender earnings: the cTSH price stays put, and the upfront fee goes to protocol revenue.
    function test_Origination_DoesNotRaiseThePrice() public {
        _openShareLoan();
        assertEq(pool.upfrontFeesCollected(), 200_000e18);
        assertEq(pool.protocolRevenue(), 200_000e18);
        assertEq(pool.totalPoolAssets(), LIQUIDITY);
        assertEq(pool.exchangeRate(), 1e18);
        assertEq(pool.earnedInterestOf(lender), 0);
    }

    /// @notice Interest that has accrued but not been repaid is never counted, so the price stays put.
    function test_UnpaidInterest_DoesNotRaiseThePrice() public {
        _openShareLoan();
        _advanceTime(73 days);
        assertEq(pool.totalDebtOf(borrower), 10_160_000e18);
        assertEq(pool.exchangeRate(), 1e18);
        assertEq(pool.earnedInterestOf(lender), 0);
    }

    /// @notice A partial repayment pays interest first; 75% of that interest reaches lenders, 20% the reserve and 5% insurance.
    function test_PartialRepayment_RaisesThePriceByWhatWasPaid() public {
        _openShareLoan();
        _advanceTime(73 days);
        _repay(borrower, 500_000e18);
        assertEq(pool.totalPoolAssets(), 100_120_000e18);
        assertEq(pool.reserveBalance(), 32_000e18);
        assertEq(pool.insuranceBalance(), 8_000e18);
        assertEq(pool.upfrontFeesCollected(), 200_000e18);
    }

    /// @notice Interest paid by the borrower raises the lender's balance; a later lender gets fewer cTSH per nTZS.
    function test_Interest_FlowsToLendersAndRaisesThePrice() public {
        _openShareLoan();
        _advanceTime(73 days);
        _repayAll(borrower);
        assertEq(pool.exchangeRate(), 1.0012e18);
        assertEq(pool.suppliedBalanceOf(lender), 100_120_000e18);
        assertEq(pool.earnedInterestOf(lender), 120_000e18);
        _supply(secondLender, 100_120_000e18);
        assertEq(ctsh.balanceOf(secondLender), 100_000_000e18);
        assertEq(pool.earnedInterestOf(secondLender), 0);
    }

    /// @notice Liquidity and utilization follow borrowing and repayment.
    function test_LiquidityAndUtilization_TrackTheLoan() public {
        _openShareLoan();
        assertEq(pool.availableCash(), 90_000_000e18);
        assertEq(pool.totalBorrowedPrincipal(), 10_000_000e18);
        assertEq(pool.utilizationBps(), 1000);
        _repayAll(borrower);
        assertEq(pool.totalBorrowedPrincipal(), 0);
        assertEq(pool.utilizationBps(), 0);
    }

    /// @notice Every nTZS of interest is split exactly 75% lenders / 20% reserve / 5% insurance, with nothing left over.
    function test_InterestSplit_AddsUpExactly() public {
        _openShareLoan();
        _advanceTime(73 days);
        _repayAll(borrower);
        uint256 interest = 160_000e18;
        assertEq(pool.reserveBalance(), interest * 20 / 100);
        assertEq(pool.insuranceBalance(), interest * 5 / 100);
        assertEq(pool.totalPoolAssets() - LIQUIDITY, interest * 75 / 100);
        assertEq(pool.protocolRevenue(), 200_000e18 + interest * 20 / 100);
    }
}
