// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseTest} from "./BaseTest.sol";
import {MockERC20} from "../src/MockERC20.sol";

/// @title BorrowerTest
/// @notice Borrower-side scenarios: collateral, borrowing limit, fee, interest, repayment and collateral withdrawal.
contract BorrowerTest is BaseTest {
    /// @notice Depositing records the balance and moves the tokens into custody.
    function test_Deposit_RecordsTheBalanceAndHoldsTheTokens() public {
        _deposit(borrower, nmb, 1_000e18);
        assertEq(collateralManager.collateralBalances(borrower, address(nmb)), 1_000e18);
        assertEq(nmb.balanceOf(address(collateralManager)), 1_000e18);
        assertEq(nmb.balanceOf(borrower), STARTING_COLLATERAL - 1_000e18);
    }

    /// @notice Assets other than CRDB and NMB cannot be deposited.
    function test_Deposit_RevertsForAnUnsupportedAsset() public {
        MockERC20 unlisted = new MockERC20("Unlisted", "UNL");
        vm.expectRevert(bytes("BAD_DEPOSIT"));
        vm.prank(borrower);
        pool.depositCollateral(address(unlisted), 1e18);
    }

    /// @notice Depositing zero is rejected.
    function test_Deposit_RevertsOnZeroAmount() public {
        vm.expectRevert(bytes("BAD_DEPOSIT"));
        vm.prank(borrower);
        pool.depositCollateral(address(nmb), 0);
    }

    /// @notice Only the pool can move collateral.
    function test_Collateral_OnlyThePoolCanMoveIt() public {
        vm.expectRevert(bytes("ONLY_POOL"));
        vm.prank(borrower);
        collateralManager.depositCollateral(borrower, address(nmb), 1e18);
        vm.expectRevert(bytes("ONLY_POOL"));
        vm.prank(borrower);
        collateralManager.releaseCollateral(borrower, address(nmb), 1e18);
    }

    /// @notice Collateral value and the borrowing limit (60%) add up over both share tokens.
    function test_CollateralValueAndBorrowLimit_UseTheDemoPrices() public {
        _deposit(borrower, nmb, 10_000e18);
        assertEq(collateralManager.getCollateralValue(borrower), 17_800_000e18);
        assertEq(collateralManager.getBorrowCapacity(borrower), 10_680_000e18);
        _deposit(borrower, crdb, 1_000e18);
        assertEq(collateralManager.getCollateralValue(borrower), 20_600_000e18);
        assertEq(collateralManager.getBorrowCapacity(borrower), 12_360_000e18);
        (uint256 debt, uint256 value, uint256 capacity) = pool.getLoanInfo(borrower);
        assertEq(debt, 0);
        assertEq(value, 20_600_000e18);
        assertEq(capacity, 12_360_000e18);
    }

    /// @notice Only the demo admin can change a demo price, and the borrowing limit follows it.
    function test_DemoPrice_OnlyTheAdminCanSetItAndItMovesTheLimit() public {
        _deposit(borrower, nmb, 10_000e18);
        _expectNotOwner(stranger);
        vm.prank(stranger);
        oracle.setPrice(address(nmb), 1e18);
        vm.prank(admin);
        oracle.setPrice(address(nmb), 890e18);
        assertEq(collateralManager.getBorrowCapacity(borrower), 5_340_000e18);
    }

    /// @notice Borrowing pays the amount minus the one-time 2% fee and books the full amount as debt.
    function test_Borrow_PaysNetOfTheFixedFee() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 10_000e18);
        uint256 balanceBefore = ntzs.balanceOf(borrower);
        _borrow(borrower, 10_000_000e18);
        assertEq(ntzs.balanceOf(borrower) - balanceBefore, 9_800_000e18);
        assertEq(pool.totalDebtOf(borrower), 10_000_000e18);
        assertEq(pool.totalBorrowedPrincipal(), 10_000_000e18);
        assertEq(pool.availableCash(), 90_000_000e18);
    }

    /// @notice The exact borrow limit is allowed, one wei more is not.
    function test_Borrow_AtExactLimitSucceedsAndOneWeiMoreFails() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 10_000e18);
        vm.expectRevert(bytes("EXCEEDS_BORROW_CAPACITY"));
        vm.prank(borrower);
        pool.borrow(10_680_000e18 + 1);
        _borrow(borrower, 10_680_000e18);
        assertEq(pool.totalDebtOf(borrower), 10_680_000e18);
    }

    /// @notice Without collateral nothing can be borrowed.
    function test_Borrow_RevertsWithoutCollateral() public {
        _supply(lender, LIQUIDITY);
        vm.expectRevert(bytes("EXCEEDS_BORROW_CAPACITY"));
        vm.prank(borrower);
        pool.borrow(1e18);
    }

    /// @notice Borrowing zero is rejected.
    function test_Borrow_RevertsOnZeroAmount() public {
        vm.expectRevert(bytes("ZERO_AMOUNT"));
        vm.prank(borrower);
        pool.borrow(0);
    }

    /// @notice A loan larger than the pool's idle cash is rejected.
    function test_Borrow_RevertsWhenThePoolHasNotEnoughCash() public {
        _supply(lender, 1_000_000e18);
        _deposit(borrower, nmb, 10_000e18);
        vm.expectRevert(bytes("INSUFFICIENT_CASH"));
        vm.prank(borrower);
        pool.borrow(2_000_000e18);
    }

    /// @notice Borrowing stops at 90% utilization.
    function test_Borrow_StopsAtTheUtilizationCap() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 100_000e18);
        vm.expectRevert(bytes("UTILIZATION_CAP"));
        vm.prank(borrower);
        pool.borrow(90_000_000e18 + 1);
        _borrow(borrower, 90_000_000e18);
        assertEq(pool.totalBorrowedPrincipal(), 90_000_000e18);
    }

    /// @notice Once utilisation reaches 90%, every further borrow is refused until it comes back down.
    function test_Borrow_IsPausedAtNinetyPercentUtilization() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 100_000e18);
        _borrow(borrower, 90_000_000e18);
        assertTrue(pool.borrowingPaused());
        vm.expectRevert(bytes("BORROWING_PAUSED"));
        vm.prank(borrower);
        pool.borrow(1e18);
        _repayAll(borrower);
        assertFalse(pool.borrowingPaused());
        _borrow(borrower, 1_000_000e18);
    }

    /// @notice A user with an open loan cannot borrow again, even after a partial repayment.
    function test_Borrow_RevertsWhileALoanIsOpen() public {
        _openShareLoan();
        vm.expectRevert(bytes("LOAN_ALREADY_OPEN"));
        vm.prank(borrower);
        pool.borrow(1e18);
        _repay(borrower, 1_000_000e18);
        vm.expectRevert(bytes("LOAN_ALREADY_OPEN"));
        vm.prank(borrower);
        pool.borrow(1e18);
    }

    /// @notice Once the loan is repaid in full the user can borrow again, and the new loan starts clean.
    function test_Borrow_AllowedAgainAfterFullRepayment() public {
        _openShareLoan();
        _advanceTime(10 days);
        _repayAll(borrower);
        assertEq(pool.totalDebtOf(borrower), 0);
        _borrow(borrower, 1_000_000e18);
        assertEq(pool.totalDebtOf(borrower), 1_000_000e18);
    }

    /// @notice Interest builds up at the utilisation-based rate: a 10% utilised pool charges 8% a year, so 73 days cost 1.6% of the principal.
    function test_Interest_AccruesAtTheDemoRate() public {
        _openShareLoan();
        _advanceTime(73 days);
        assertEq(pool.totalDebtOf(borrower), 10_160_000e18);
        _advanceTime(73 days);
        assertEq(pool.totalDebtOf(borrower), 10_320_000e18);
    }

    /// @notice A partial repayment pays interest first, then principal.
    function test_Repay_PaysInterestFirstThenPrincipal() public {
        _openShareLoan();
        _advanceTime(73 days);
        _repay(borrower, 500_000e18);
        (uint256 principal, uint256 interest,) = pool.loans(borrower);
        assertEq(interest, 0);
        assertEq(principal, 9_660_000e18);
        assertEq(pool.totalBorrowedPrincipal(), 9_660_000e18);
    }

    /// @notice Repaying more than the debt only takes the debt.
    function test_Repay_IsCappedAtTheDebt() public {
        _openShareLoan();
        uint256 balanceBefore = ntzs.balanceOf(borrower);
        _repay(borrower, 50_000_000e18);
        assertEq(balanceBefore - ntzs.balanceOf(borrower), 10_000_000e18);
        assertEq(pool.totalDebtOf(borrower), 0);
    }

    /// @notice Repaying with no debt is rejected.
    function test_Repay_RevertsWithoutDebt() public {
        vm.startPrank(borrower);
        ntzs.approve(address(pool), 1e18);
        vm.expectRevert(bytes("NOTHING_TO_REPAY"));
        pool.repay(1e18);
        vm.stopPrank();
    }

    /// @notice Repaying everything clears the debt even after interest has built up.
    function test_RepayAll_ClearsTheDebtExactly() public {
        _openShareLoan();
        _advanceTime(73 days);
        _repayAll(borrower);
        assertEq(pool.totalDebtOf(borrower), 0);
        assertEq(pool.totalBorrowedPrincipal(), 0);
    }

    /// @notice Collateral can be taken back only while the rest still covers the debt.
    function test_WithdrawCollateral_OnlyWhileTheDebtStaysCovered() public {
        _openShareLoan();
        vm.prank(borrower);
        pool.withdrawCollateral(address(nmb), 600e18);
        vm.expectRevert(bytes("UNDERCOLLATERALISED"));
        vm.prank(borrower);
        pool.withdrawCollateral(address(nmb), 100e18);
    }

    /// @notice After full repayment all collateral comes back.
    function test_WithdrawCollateral_EverythingAfterRepayment() public {
        _openShareLoan();
        _advanceTime(73 days);
        _repayAll(borrower);
        vm.prank(borrower);
        pool.withdrawCollateral(address(nmb), 10_000e18);
        assertEq(nmb.balanceOf(borrower), STARTING_COLLATERAL);
        assertEq(collateralManager.collateralBalances(borrower, address(nmb)), 0);
    }
}
