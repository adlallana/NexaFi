// // SPDX-License-Identifier: MIT
// pragma solidity ^0.8.24;

// import {BaseTest} from "./BaseTest.sol";

// /// @title LiquidationTest
// /// @notice Liquidation of unhealthy loans: eligibility, the 50% minimum, the 8% split (5% liquidator, 3% insurance), lender accounting and bad-debt write-off.
// contract LiquidationTest is BaseTest {
//     /// @notice Standard scenario: 100M liquidity, borrower locks 10,000 NMB (17.8M) and borrows the 10.68M limit.
//     function _openMaxLoan() internal {
//         _supply(lender, LIQUIDITY);
//         _deposit(borrower, nmb, 10_000e18);
//         _borrow(borrower, 10_680_000e18);
//     }

//     /// @notice The repayment that exactly uses up collateral worth `value` once the 8% (5% + 3%) is added. Computed at run time because the result is not a whole number of wei.
//     function _repayForValue(uint256 value) internal pure returns (uint256) {
//         return value * 10_000 / 10_800;
//     }

//     /// @notice tNMB the borrower still has locked in the pool.
//     function _nmbLocked() internal view returns (uint256) {
//         return collateralManager.collateralBalances(borrower, address(nmb));
//     }

//     /// @notice tNMB the insurance fund has received from liquidations.
//     function _nmbInsurance() internal view returns (uint256) {
//         return collateralManager.insuranceCollateral(address(nmb));
//     }

//     /// @notice A loan at its borrowing limit is still safe: debt is below 75% of collateral value.
//     function test_HealthFactor_IsAboveOneAtTheBorrowLimit() public {
//         _openMaxLoan();
//         assertGt(pool.healthFactorOf(borrower), 1e18);
//         assertEq(pool.healthFactorOf(stranger), type(uint256).max);
//     }

//     /// @notice A healthy loan cannot be liquidated.
//     function test_Liquidate_RevertsWhileHealthy() public {
//         _openMaxLoan();
//         vm.startPrank(liquidator);
//         ntzs.approve(address(pool), 1_000_000e18);
//         vm.expectRevert(bytes("HEALTHY"));
//         pool.liquidate(borrower, address(nmb), 1_000_000e18);
//         vm.stopPrank();
//     }

//     /// @notice A price drop below the 75% threshold makes the loan liquidatable.
//     function test_HealthFactor_FallsBelowOneAfterAPriceDrop() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         assertLt(pool.healthFactorOf(borrower), 1e18);
//     }

//     /// @notice Repaying exactly the 50% minimum: the liquidator pays 5.34M and gets collateral worth that plus 5%.
//     function test_Liquidate_MinimumRepaymentPaysTheLiquidator() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         uint256 ntzsBefore = ntzs.balanceOf(liquidator);
//         _liquidate(liquidator, borrower, nmb, 5_340_000e18);
//         assertEq(ntzsBefore - ntzs.balanceOf(liquidator), 5_340_000e18);
//         assertEq(nmb.balanceOf(liquidator), 5_607e18);
//     }

//     /// @notice The same liquidation sends 3% to insurance and leaves the borrower the rest of the collateral.
//     function test_Liquidate_MinimumRepaymentFundsInsurance() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         _liquidate(liquidator, borrower, nmb, 5_340_000e18);
//         assertEq(_nmbInsurance(), 160.2e18);
//         assertEq(_nmbLocked(), 10_000e18 - 5_607e18 - 160.2e18);
//     }

//     /// @notice The same liquidation halves the debt and leaves lenders' assets unchanged (it was all principal).
//     function test_Liquidate_MinimumRepaymentLeavesLendersWhole() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         _liquidate(liquidator, borrower, nmb, 5_340_000e18);
//         assertEq(pool.totalDebtOf(borrower), 5_340_000e18);
//         assertEq(pool.totalBorrowedPrincipal(), 5_340_000e18);
//         assertEq(pool.totalPoolAssets(), LIQUIDITY);
//     }

//     /// @notice Repaying less than half the debt is refused.
//     function test_Liquidate_RevertsBelowTheMinimum() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         vm.startPrank(liquidator);
//         ntzs.approve(address(pool), 5_339_999e18);
//         vm.expectRevert(bytes("BELOW_MIN_LIQUIDATION"));
//         pool.liquidate(borrower, address(nmb), 5_339_999e18);
//         vm.stopPrank();
//     }

//     /// @notice A liquidator may choose more than the minimum; collateral scales with the repayment.
//     function test_Liquidate_MoreThanTheMinimum() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         _liquidate(liquidator, borrower, nmb, 8_000_000e18);
//         assertEq(nmb.balanceOf(liquidator), 8_400e18);
//         assertEq(_nmbInsurance(), 240e18);
//         assertEq(pool.totalDebtOf(borrower), 2_680_000e18);
//     }

//     /// @notice Offering more than the debt when the collateral cannot cover it: the repayment shrinks to what the collateral is worth.
//     function test_Liquidate_FullAmountShrinksTheRepayment() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         uint256 ntzsBefore = ntzs.balanceOf(liquidator);
//         _liquidate(liquidator, borrower, nmb, 20_000_000e18);
//         assertEq(ntzsBefore - ntzs.balanceOf(liquidator), _repayForValue(10_000_000e18));
//     }

//     /// @notice In that case all collateral is taken, split 5/8 to the liquidator and 3/8 to insurance, and the loan is written off.
//     function test_Liquidate_FullAmountTakesAllCollateral() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         _liquidate(liquidator, borrower, nmb, 20_000_000e18);
//         assertEq(nmb.balanceOf(liquidator), 6_250e18);
//         assertEq(_nmbInsurance(), 3_750e18);
//         assertEq(_nmbLocked(), 0);
//         assertEq(pool.totalDebtOf(borrower), 0);
//     }

//     /// @notice Opens a 20,000 tNMB loan and drops the price to 600 so it can be liquidated with room to spare.
//     function _openWellCoveredLiquidatableLoan() internal {
//         _supply(lender, LIQUIDITY);
//         _deposit(borrower, nmb, 20_000e18);
//         _borrow(borrower, 10_680_000e18);
//         _setPrice(nmb, 1_000e18);
//         _setPrice(nmb, 600e18);
//     }

//     /// @notice A full liquidation of a well-covered loan clears it and pays the liquidator 5% over the repayment.
//     function test_Liquidate_FullRepaymentClearsAWellCoveredLoan() public {
//         _openWellCoveredLiquidatableLoan();
//         assertLt(pool.healthFactorOf(borrower), 1e18);
//         _liquidate(liquidator, borrower, nmb, 10_680_000e18);
//         assertEq(pool.totalDebtOf(borrower), 0);
//         assertEq(nmb.balanceOf(liquidator), 18_690e18);
//     }

//     /// @notice That full liquidation also funds insurance and leaves the borrower the rest of the collateral.
//     function test_Liquidate_FullRepaymentSplitsTheCollateral() public {
//         _openWellCoveredLiquidatableLoan();
//         _liquidate(liquidator, borrower, nmb, 10_680_000e18);
//         assertEq(_nmbInsurance(), 534e18);
//         assertEq(_nmbLocked(), 20_000e18 - 18_690e18 - 534e18);
//     }

//     /// @notice A borrower cannot liquidate their own loan.
//     function test_Liquidate_RevertsForSelf() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         vm.startPrank(borrower);
//         ntzs.approve(address(pool), 1_000e18);
//         vm.expectRevert(bytes("SELF_LIQUIDATION"));
//         pool.liquidate(borrower, address(nmb), 1_000e18);
//         vm.stopPrank();
//     }

//     /// @notice An account with no loan cannot be liquidated.
//     function test_Liquidate_RevertsWithoutDebt() public {
//         vm.startPrank(liquidator);
//         vm.expectRevert(bytes("NO_DEBT"));
//         pool.liquidate(stranger, address(nmb), 1e18);
//         vm.stopPrank();
//     }

//     /// @notice Only tCRDB and tNMB can be taken.
//     function test_Liquidate_RevertsForAnotherAsset() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         vm.startPrank(liquidator);
//         vm.expectRevert(bytes("BAD_ASSET"));
//         pool.liquidate(borrower, address(ntzs), 1e18);
//         vm.stopPrank();
//     }

//     /// @notice A loan can become liquidatable through interest alone, with no price change: 90M borrowed at the 48% rate grows past 75% of 178M collateral after about 368 days.
//     function test_Liquidate_AfterInterestPushesTheLoanOverTheThreshold() public {
//         _supply(lender, LIQUIDITY);
//         _deposit(borrower, nmb, 100_000e18);
//         _borrow(borrower, 90_000_000e18);
//         assertGt(pool.healthFactorOf(borrower), 1e18);
//         _advanceTime(600 days);
//         assertLt(pool.healthFactorOf(borrower), 1e18);
//         _liquidate(liquidator, borrower, nmb, pool.totalDebtOf(borrower) / 2);
//         assertGt(nmb.balanceOf(liquidator), 0);
//     }

//     /// @notice Shared setup: the full-limit loan, the price crashing to 500, and a liquidator offering the whole debt.
//     function _runBadDebtScenario() internal {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         _setPrice(nmb, 500e18);
//         _liquidate(liquidator, borrower, nmb, 10_680_000e18);
//     }

//     /// @notice All collateral is taken, split 5/8 to the liquidator and 3/8 to insurance.
//     function test_Liquidate_BadDebt_SplitsAllCollateral() public {
//         _runBadDebtScenario();
//         assertEq(nmb.balanceOf(liquidator), 6_250e18);
//         assertEq(_nmbInsurance(), 3_750e18);
//         assertEq(_nmbLocked(), 0);
//     }

//     /// @notice The loan record is cleared.
//     function test_Liquidate_BadDebt_ClearsTheLoan() public {
//         _runBadDebtScenario();
//         (uint256 principal,,) = pool.loans(borrower);
//         assertEq(principal, 0);
//         assertEq(pool.totalDebtOf(borrower), 0);
//     }

//     /// @notice With an empty insurance fund nothing covers the loss, and the protocol revenue is untouched.
//     function test_Liquidate_BadDebt_NothingToCoverTheLoss() public {
//         _runBadDebtScenario();
//         assertEq(pool.insuranceBalance(), 0);
//         assertEq(pool.insuranceLossesCovered(), 0);
//         assertEq(pool.protocolRevenue(), 427_200e18);
//     }

//     /// @notice The unpaid principal leaves pool assets and the cTSH price falls.
//     function test_Liquidate_BadDebt_LendersTakeTheLoss() public {
//         _runBadDebtScenario();
//         assertEq(pool.totalBorrowedPrincipal(), 0);
//         assertEq(pool.totalPoolAssets(), LIQUIDITY - 10_680_000e18 + _repayForValue(5_000_000e18));
//         assertLt(pool.exchangeRate(), 1e18);
//     }

//     /// @notice Pool cash: 100M, minus the 10.68M loan paid out net of its 427,200 fee, plus what the liquidator repaid.
//     function test_Liquidate_BadDebt_PoolCash() public {
//         _runBadDebtScenario();
//         uint256 repaid = _repayForValue(5_000_000e18);
//         assertEq(ntzs.balanceOf(address(pool)), LIQUIDITY - 10_252_800e18 + repaid);
//     }

//     /// @notice Builds 500 nTZS of insurance from interest, then crashes the price so the loan is bad debt.
//     function _openLoanWithInsuranceAndCrash() internal {
//         _openMaxLoan();
//         _advanceTime(30 days);
//         _repay(borrower, 10_000e18);
//         _setPrice(nmb, 1_000e18);
//         _setPrice(nmb, 500e18);
//     }

//     /// @notice Insurance built from earlier interest is spent on bad-debt principal first.
//     function test_Liquidate_BadDebt_InsuranceCoversFirst() public {
//         _openLoanWithInsuranceAndCrash();
//         assertEq(pool.insuranceBalance(), 500e18);
//         _liquidate(liquidator, borrower, nmb, 20_000_000e18);
//         assertEq(pool.insuranceBalance(), 0);
//         assertGe(pool.insuranceLossesCovered(), 500e18);
//     }

//     /// @notice After the write-off no principal is left lent out.
//     function test_Liquidate_BadDebt_InsuranceCase_ClearsPrincipal() public {
//         _openLoanWithInsuranceAndCrash();
//         _liquidate(liquidator, borrower, nmb, 20_000_000e18);
//         assertEq(pool.totalBorrowedPrincipal(), 0);
//     }

//     /// @notice A borrower who is liquidated can start over with a fresh loan.
//     function test_AfterWriteOff_BorrowerCanBorrowAgain() public {
//         _openMaxLoan();
//         _setPrice(nmb, 1_000e18);
//         _setPrice(nmb, 500e18);
//         _liquidate(liquidator, borrower, nmb, 10_680_000e18);
//         _setPrice(nmb, 750e18);
//         _setPrice(nmb, 1_125e18);
//         _setPrice(nmb, 1_687e18);
//         _setPrice(nmb, NMB_PRICE);
//         _deposit(borrower, nmb, 1_000e18);
//         _borrow(borrower, 1_000_000e18);
//         assertEq(pool.totalDebtOf(borrower), 1_000_000e18);
//     }
// }
