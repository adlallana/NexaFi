// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {CTSH} from "./CTSH.sol";
import {CollateralManager} from "./CollateralManager.sol";

/// @title LendingPool
/// @notice Demo lending pool. Lenders supply nTZS and receive cTSH; borrowers lock CRDB or NMB share tokens and borrow nTZS.
/// The borrow rate follows pool utilisation (cheap when the pool is idle, expensive when it is tight) and accrues every second. A 4% upfront fee is charged once at origination.
/// Interest paid by borrowers is split: 75% to lenders (it raises the cTSH price), 20% to the protocol reserve and 5% to the protocol insurance fund. The 4% upfront fee goes entirely to protocol revenue. Borrowing and accruing interest never raise the cTSH price, and unpaid interest is never counted.
/// Protocol revenue and insurance are tracked as numbers only (no wallet receives them) and are excluded from lender assets and lendable cash. The insurance fund pays first for bad debt before lenders lose anything.
/// Borrowing pauses for everyone when utilisation reaches 90%. Anyone can liquidate a loan whose debt exceeds 75% of its collateral value; debt left after the collateral runs out is written off against lenders. The pool's nTZS is tracked in an internal counter, never read from the token balance, so sending tokens straight to the pool cannot move the cTSH price (the donation / share-inflation attack).
/// Borrowing, collateral withdrawals and liquidations are blocked for a borrower while any of their collateral assets is frozen by the oracle after a price move of 25% or more.
/// The owner (the demo admin) has two powers: an emergency pause that stops new supply, new borrows and new collateral deposits (repayments, withdrawals, collateral withdrawals and liquidations always keep working), and upgrading the contract logic.
/// UPGRADEABLE (UUPS): this contract is used behind an ERC1967 proxy. All balances, loans and settings live in the proxy and survive an upgrade. New state variables may only be added at the END of the storage list, never inserted or reordered.
contract LendingPool is Initializable, OwnableUpgradeable, ReentrancyGuard, UUPSUpgradeable {
    using SafeERC20 for IERC20;

    /// @notice One loan per borrower.
    struct Loan {
        uint256 principalOutstanding;
        uint256 accruedInterestOutstanding;
        uint256 rateSnapshot; // value of `cumulativeRate` when interest was last added to this loan
    }

    uint256 public constant BPS = 10_000;
    /// @notice Length of one interest year.
    uint256 public constant SECONDS_PER_YEAR = 365 days;

    // ── Utilisation-based borrow rate (annual, simple, accrued every second) ──
    // The rate rises in three straight-line stretches: 4% to 12% as utilisation goes from 0% to 40%, 12% to 24% from 40% to 80%, and 24% to 48% from 80% to 90%.
    /// @notice Borrow rate at 0% utilisation: 4% a year (the starting point of the curve).
    uint256 public constant RATE_BASE_BPS = 400;
    /// @notice Utilisation where the first stretch ends: 40%.
    uint256 public constant UTIL_TIER1_BPS = 4_000;
    /// @notice Utilisation where the second stretch ends: 80%.
    uint256 public constant UTIL_TIER2_BPS = 8_000;
    /// @notice Borrow rate at 40% utilisation: 12% a year.
    uint256 public constant RATE_TIER1_BPS = 1_200;
    /// @notice Borrow rate at 80% utilisation: 24% a year.
    uint256 public constant RATE_TIER2_BPS = 2_400;
    /// @notice Borrow rate at 90% utilisation: 48% a year.
    uint256 public constant RATE_AT_CAP_BPS = 4_800;

    /// @notice The demo upfront fee: 4% of the loan amount, charged once at loan origination (never again).
    uint256 public constant DEMO_BORROW_FEE_BPS = 400;
    /// @notice Borrowing is paused for everyone once this share of pool assets is lent out (90%), so some cash always remains for withdrawals.
    uint256 public constant MAX_UTILIZATION_BPS = 9_000;

    // ── Liquidation ──
    /// @notice A liquidation must repay at least this share of the loan's debt: 50%. The liquidator may repay more, up to the whole debt.
    uint256 public constant MIN_LIQUIDATION_BPS = 5_000;
    /// @notice Extra collateral a liquidator receives on top of the debt repaid: 5%.
    uint256 public constant LIQUIDATION_BONUS_BPS = 500;
    /// @notice Extra collateral taken for the protocol insurance fund on top of the debt repaid: 3%. The borrower loses 8% in total (5% + 3%).
    uint256 public constant LIQUIDATION_INSURANCE_BPS = 300;

    // ── How interest paid by borrowers is shared ──
    /// @notice Share of interest paid that goes to lenders: 75%.
    uint256 public constant LENDER_INTEREST_BPS = 7_500;
    /// @notice Share of interest paid that goes to the protocol reserve: 20%.
    uint256 public constant RESERVE_INTEREST_BPS = 2_000;
    /// @notice Share of interest paid that goes to the protocol insurance fund: 5%.
    uint256 public constant INSURANCE_INTEREST_BPS = 500;

    /// @notice The nTZS token.
    IERC20 public ntzs;
    /// @notice The cTSH receipt token.
    CTSH public ctsh;
    /// @notice Holds borrower collateral (the collateral manager proxy).
    CollateralManager public collateralManager;

    /// @notice nTZS the pool accounts for, moved only by supply, withdraw, borrow, repay and liquidate. nTZS sent to the pool any other way is ignored (and locked), which is what stops donation-based share-price inflation.
    uint256 public trackedCash;
    /// @notice True while the owner has paused new supply, borrows and collateral deposits.
    bool public emergencyPaused;
    /// @notice Principal currently lent to borrowers.
    uint256 public totalBorrowedPrincipal;
    /// @notice Upfront fees collected at loan origination: protocol revenue, held out of lender assets and lendable cash.
    uint256 public upfrontFeesCollected;
    /// @notice The protocol reserve's share of interest paid (20%): protocol revenue, held out of lender assets and lendable cash.
    uint256 public reserveBalance;
    /// @notice The protocol insurance fund in nTZS (5% of interest paid, minus any bad debt it has covered): held out of lender assets and lendable cash.
    uint256 public insuranceBalance;
    /// @notice Total bad debt the insurance fund has covered so far, in nTZS.
    uint256 public insuranceLossesCovered;
    /// @notice Running total of (borrow rate x time), 1e18 = a 100% rate held for one year. A loan's interest is its principal times the growth of this number since the loan was last updated, so every loan pays the rate that applied while it was open.
    uint256 public cumulativeRate;
    /// @notice Last time `cumulativeRate` was brought up to date.
    uint256 public lastRateUpdate;
    /// @notice nTZS each lender has put in and not yet taken out; used only to show earned interest.
    mapping(address => uint256) public suppliedPrincipal;
    /// @notice Loan record by borrower.
    mapping(address => Loan) public loans;

    /// @notice Emitted when the owner turns the emergency pause on or off.
    event EmergencyPauseSet(bool paused);
    /// @notice Emitted when a lender supplies nTZS.
    event Supplied(address indexed lender, uint256 ntzsAmount, uint256 ctshMinted);
    /// @notice Emitted when a lender is paid nTZS for cTSH.
    event Withdrawn(address indexed lender, uint256 ntzsAmount, uint256 ctshBurned);
    /// @notice Emitted on a new borrow.
    event Borrowed(address indexed borrower, uint256 amount, uint256 fee, uint256 rateBps);
    /// @notice Emitted on a repayment.
    event Repaid(address indexed borrower, uint256 interestPaid, uint256 principalPaid);
    /// @notice Emitted when a liquidator repays part of an unhealthy loan and takes collateral.
    event Liquidated(
        address indexed borrower,
        address indexed liquidator,
        address asset,
        uint256 debtRepaid,
        uint256 collateralSeized,
        uint256 collateralToInsurance
    );
    /// @notice Emitted when debt that the collateral can no longer cover is written off against lenders.
    event BadDebtWrittenOff(
        address indexed borrower, uint256 principalWrittenOff, uint256 interestForgiven, uint256 coveredByInsurance
    );

    /// @dev Locks the logic contract itself; only the proxy can be initialised.
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /// @notice Sets up the proxy; callable once.
    /// @param admin The demo admin, who owns the pool (pause and upgrade).
    /// @param ntzsToken The nTZS token.
    /// @param ctshToken The cTSH receipt token (this pool must be set as its minter).
    /// @param collateralManagerContract The collateral custody contract (this pool must be set as its pool).
    function initialize(address admin, IERC20 ntzsToken, CTSH ctshToken, CollateralManager collateralManagerContract)
        external
        initializer
    {
        require(
            address(ntzsToken) != address(0) && address(ctshToken) != address(0)
                && address(collateralManagerContract) != address(0),
            "ZERO_ADDRESS"
        );
        __Ownable_init(admin);
        // __UUPSUpgradeable_init();
        ntzs = ntzsToken;
        ctsh = ctshToken;
        collateralManager = collateralManagerContract;
        lastRateUpdate = block.timestamp;
    }

    /// @dev Only the owner may switch the proxy to new logic.
    function _authorizeUpgrade(address) internal override onlyOwner {}

    modifier whenNotPaused() {
        require(!emergencyPaused, "PAUSED");
        _;
    }

    /// @notice Owner only. Pauses (or resumes) new supply, new borrows and new collateral deposits. Repay, withdraw, withdrawCollateral and liquidate are never paused.
    function setEmergencyPause(bool paused) external onlyOwner {
        emergencyPaused = paused;
        emit EmergencyPauseSet(paused);
    }

    // ───────────── Views ─────────────

    /// @notice nTZS the protocol holds for itself: upfront fees plus reserve plus the insurance fund. Not lender money.
    function protocolHeld() public view returns (uint256) {
        return upfrontFeesCollected + reserveBalance + insuranceBalance;
    }

    /// @notice Protocol revenue in nTZS: upfront fees plus the reserve's share of interest.
    function protocolRevenue() public view returns (uint256) {
        return upfrontFeesCollected + reserveBalance;
    }

    /// @notice Idle nTZS available for withdrawals and new loans (pool cash minus what the protocol holds for itself).
    function availableCash() public view returns (uint256) {
        return trackedCash - protocolHeld();
    }

    /// @notice Lender-owned assets: idle cash plus principal lent out. Borrowing, accruing interest and unpaid interest never change this; only repayments (up) and bad-debt write-offs (down) do.
    function totalPoolAssets() public view returns (uint256) {
        return availableCash() + totalBorrowedPrincipal;
    }

    /// @notice nTZS value of 1 cTSH, 1e18 scaled.
    function exchangeRate() public view returns (uint256) {
        uint256 ctshSupply = ctsh.totalSupply();
        return ctshSupply == 0 ? 1e18 : totalPoolAssets() * 1e18 / ctshSupply;
    }

    /// @notice Borrowed share of pool assets in bps.
    function utilizationBps() public view returns (uint256) {
        uint256 assets = totalPoolAssets();
        return assets == 0 ? 0 : totalBorrowedPrincipal * BPS / assets;
    }

    /// @notice Borrow rate (bps a year) at a given utilisation: 4% to 12% up to 40%, 12% to 24% up to 80%, 24% to 48% up to 90% (and held at 48% beyond).
    function rateAtUtilizationBps(uint256 utilization) public pure returns (uint256) {
        if (utilization <= UTIL_TIER1_BPS) {
            return RATE_BASE_BPS + (RATE_TIER1_BPS - RATE_BASE_BPS) * utilization / UTIL_TIER1_BPS;
        }
        if (utilization <= UTIL_TIER2_BPS) {
            return RATE_TIER1_BPS + (RATE_TIER2_BPS - RATE_TIER1_BPS) * (utilization - UTIL_TIER1_BPS)
                / (UTIL_TIER2_BPS - UTIL_TIER1_BPS);
        }
        if (utilization >= MAX_UTILIZATION_BPS) return RATE_AT_CAP_BPS;
        return RATE_TIER2_BPS + (RATE_AT_CAP_BPS - RATE_TIER2_BPS) * (utilization - UTIL_TIER2_BPS)
            / (MAX_UTILIZATION_BPS - UTIL_TIER2_BPS);
    }

    /// @notice True once utilisation has reached the 90% cap; all new borrows are refused until repayments or new supply bring it back down.
    function borrowingPaused() public view returns (bool) {
        return utilizationBps() >= MAX_UTILIZATION_BPS;
    }

    /// @notice The borrow rate right now (bps a year), set by current utilisation.
    function borrowRateBps() public view returns (uint256) {
        return rateAtUtilizationBps(utilizationBps());
    }

    /// @notice nTZS value of a lender's cTSH at the current price.
    function suppliedBalanceOf(address lender) public view returns (uint256) {
        return ctsh.balanceOf(lender) * exchangeRate() / 1e18;
    }

    /// @notice Interest a lender has earned so far: current supplied balance minus what they put in.
    function earnedInterestOf(address lender) public view returns (uint256) {
        uint256 supplied = suppliedBalanceOf(lender);
        uint256 principal = suppliedPrincipal[lender];
        return supplied > principal ? supplied - principal : 0;
    }

    /// @notice Total nTZS owed by `borrower`, including interest up to now.
    function totalDebtOf(address borrower) public view returns (uint256) {
        Loan storage loan = loans[borrower];
        return loan.principalOutstanding + loan.accruedInterestOutstanding + _interestSince(loan);
    }

    /// @notice Collateral value x 75% divided by debt, 1e18 scaled. Below 1e18 the loan can be liquidated. Max uint when there is no debt.
    function healthFactorOf(address borrower) public view returns (uint256) {
        uint256 debt = totalDebtOf(borrower);
        if (debt == 0) return type(uint256).max;
        return collateralManager.getLiquidationValue(borrower) * 1e18 / debt;
    }

    /// @notice A borrower's debt, collateral value and borrowing limit, all in nTZS.
    function getLoanInfo(address borrower)
        external
        view
        returns (uint256 debt, uint256 collateralValue, uint256 borrowCapacity)
    {
        debt = totalDebtOf(borrower);
        collateralValue = collateralManager.getCollateralValue(borrower);
        borrowCapacity = collateralManager.getBorrowCapacity(borrower);
    }

    // ───────────── Lenders: supply & withdraw ─────────────

    /// @notice Supplies nTZS (approve first) and mints cTSH at the current price.
    /// @param ntzsAmount Amount of nTZS to deposit.
    function supply(uint256 ntzsAmount) external nonReentrant whenNotPaused {
        _updateRate();
        uint256 rate = exchangeRate();
        require(ntzsAmount > 0 && rate > 0, "BAD_SUPPLY");
        uint256 ctshMinted = ntzsAmount * 1e18 / rate;
        require(ctshMinted > 0, "ZERO_CTSH");
        suppliedPrincipal[msg.sender] += ntzsAmount;
        trackedCash += ntzsAmount;
        ntzs.safeTransferFrom(msg.sender, address(this), ntzsAmount);
        ctsh.mint(msg.sender, ctshMinted);
        emit Supplied(msg.sender, ntzsAmount, ctshMinted);
    }

    /// @notice Burns cTSH (approve first) and pays out nTZS at the current price, as long as the pool has enough idle cash; otherwise it reverts.
    /// @param ctshAmount cTSH to burn.
    function withdraw(uint256 ctshAmount) external nonReentrant {
        _updateRate();
        uint256 held = ctsh.balanceOf(msg.sender);
        require(ctshAmount > 0 && ctshAmount <= held, "BAD_AMOUNT");
        uint256 ntzsOwed = ctshAmount * exchangeRate() / 1e18;
        require(ntzsOwed > 0, "ZERO_NTZS");
        require(ntzsOwed <= availableCash(), "INSUFFICIENT_LIQUIDITY");
        suppliedPrincipal[msg.sender] -= suppliedPrincipal[msg.sender] * ctshAmount / held;
        trackedCash -= ntzsOwed;
        IERC20(address(ctsh)).safeTransferFrom(msg.sender, address(this), ctshAmount);
        ctsh.burn(ctshAmount);
        ntzs.safeTransfer(msg.sender, ntzsOwed);
        emit Withdrawn(msg.sender, ntzsOwed, ctshAmount);
    }

    // ───────────── Borrowers: collateral, borrow & repay ─────────────

    /// @notice Locks collateral (CRDB or NMB) for the caller (approve the CollateralManager first).
    function depositCollateral(address asset, uint256 amount) external nonReentrant whenNotPaused {
        collateralManager.depositCollateral(msg.sender, asset, amount);
    }

    /// @notice Releases collateral if the remaining collateral still covers the debt within the borrowing limit (everything once the loan is repaid).
    function withdrawCollateral(address asset, uint256 amount) external nonReentrant {
        require(!collateralManager.hasFrozenCollateral(msg.sender), "PRICE_FROZEN");
        collateralManager.releaseCollateral(msg.sender, asset, amount);
        require(totalDebtOf(msg.sender) <= collateralManager.getBorrowCapacity(msg.sender), "UNDERCOLLATERALISED");
    }

    /// @notice Borrows `amount` nTZS against the caller's collateral; pays out `amount` minus the one-time upfront fee.
    function borrow(uint256 amount) external nonReentrant whenNotPaused {
        require(amount > 0, "ZERO_AMOUNT");
        require(!borrowingPaused(), "BORROWING_PAUSED");
        require(!collateralManager.hasFrozenCollateral(msg.sender), "PRICE_FROZEN");
        require(amount <= availableCash(), "INSUFFICIENT_CASH");
        require((totalBorrowedPrincipal + amount) * BPS <= totalPoolAssets() * MAX_UTILIZATION_BPS, "UTILIZATION_CAP");
        _accrue(msg.sender);
        loans[msg.sender].principalOutstanding += amount;
        require(totalDebtOf(msg.sender) <= collateralManager.getBorrowCapacity(msg.sender), "EXCEEDS_BORROW_CAPACITY");
        uint256 fee = amount * DEMO_BORROW_FEE_BPS / BPS;
        // The upfront fee is protocol revenue, held out of lender assets, so the cTSH price does not move when a loan starts.
        upfrontFeesCollected += fee;
        totalBorrowedPrincipal += amount;
        trackedCash -= amount - fee;
        ntzs.safeTransfer(msg.sender, amount - fee);
        emit Borrowed(msg.sender, amount, fee, borrowRateBps()); // the pool rate (bps a year) once this loan is counted
    }

    /// @notice Repays debt (approve first): interest first, then principal. An amount above the debt repays only the debt.
    function repay(uint256 amount) external nonReentrant {
        _repay(amount);
    }

    /// @notice Repays the exact debt at execution time (approve a small buffer first), so no dust remains.
    function repayAll() external nonReentrant {
        _repay(type(uint256).max);
    }

    // ───────────── Liquidation ─────────────

    /// @notice Repays an unhealthy loan (approve nTZS first). The liquidator receives `asset` collateral worth the repayment plus 5%; a further 3% goes to the protocol insurance fund (the borrower loses 8% in total).
    /// Allowed only while the borrower's debt exceeds 75% of their collateral value. The repayment must be at least 50% of the debt and can be up to all of it.
    /// If the chosen collateral is worth less than that, the liquidator takes all of it and repays proportionally less.
    /// If the borrower is left with no collateral at all, the remaining debt is written off: the insurance fund covers it first, lenders bear the rest.
    /// @param borrower The account whose loan is liquidated.
    /// @param asset Which collateral token to take (tCRDB or tNMB).
    /// @param repayAmount nTZS the liquidator offers to repay: at least 50% of the debt; more than the debt repays only the debt.
    function liquidate(address borrower, address asset, uint256 repayAmount) external nonReentrant {
        uint256 wanted = _checkLiquidatable(borrower, asset, repayAmount);
        (uint256 repayment, uint256 toLiquidator, uint256 toInsurance) = _liquidationAmounts(borrower, asset, wanted);
        require(repayment > 0 && toLiquidator > 0, "NOTHING_TO_LIQUIDATE");
        _settleLiquidation(borrower, asset, repayment, toLiquidator, toInsurance);
    }

    // ───────────── Internals ─────────────

    /// @dev All the checks a liquidation must pass; accrues interest and returns the amount to repay (the offer, capped at the debt).
    function _checkLiquidatable(address borrower, address asset, uint256 repayAmount)
        internal
        returns (uint256 wanted)
    {
        require(borrower != msg.sender, "SELF_LIQUIDATION");
        require(collateralManager.isSupported(asset), "BAD_ASSET");
        require(!collateralManager.hasFrozenCollateral(borrower), "PRICE_FROZEN");
        _accrue(borrower);
        uint256 debt = _storedDebt(borrower);
        require(debt > 0, "NO_DEBT");
        require(healthFactorOf(borrower) < 1e18, "HEALTHY");
        uint256 minRepay = debt * MIN_LIQUIDATION_BPS / BPS;
        if (minRepay == 0) minRepay = debt; // dust loans must be cleared in one go
        require(repayAmount >= minRepay, "BELOW_MIN_LIQUIDATION");
        wanted = repayAmount > debt ? debt : repayAmount;
    }

    /// @dev Takes the liquidator's nTZS, applies it to the loan, moves the collateral and writes the loan off if nothing is left to back it.
    function _settleLiquidation(
        address borrower,
        address asset,
        uint256 repayment,
        uint256 toLiquidator,
        uint256 toInsurance
    ) internal {
        trackedCash += repayment;
        ntzs.safeTransferFrom(msg.sender, address(this), repayment);
        _applyRepayment(borrower, repayment);
        collateralManager.seizeCollateral(borrower, asset, toLiquidator, toInsurance, msg.sender);
        emit Liquidated(borrower, msg.sender, asset, repayment, toLiquidator, toInsurance);
        _writeOffIfBad(borrower);
    }

    /// @dev What a liquidation pays and takes: the repayment, the collateral for the liquidator (repayment + 5%) and the collateral for the insurance fund (3%). All capped by the collateral the borrower holds, in which case the repayment shrinks to match.
    function _liquidationAmounts(address borrower, address asset, uint256 wanted)
        internal
        view
        returns (uint256 repayment, uint256 toLiquidator, uint256 toInsurance)
    {
        repayment = wanted;
        toInsurance = collateralManager.quoteAmount(asset, wanted * LIQUIDATION_INSURANCE_BPS / BPS);
        toLiquidator = collateralManager.quoteAmount(asset, wanted * (BPS + LIQUIDATION_BONUS_BPS) / BPS);
        uint256 held = collateralManager.collateralBalances(borrower, asset);
        if (toLiquidator + toInsurance > held) (repayment, toLiquidator, toInsurance) = _cappedToHeld(asset, held);
    }

    /// @dev Everything the borrower holds, split 5/8 to the liquidator and 3/8 to insurance, and the repayment that matches it.
    function _cappedToHeld(address asset, uint256 held)
        internal
        view
        returns (uint256 repayment, uint256 toLiquidator, uint256 toInsurance)
    {
        uint256 totalBps = LIQUIDATION_BONUS_BPS + LIQUIDATION_INSURANCE_BPS;
        toInsurance = held * LIQUIDATION_INSURANCE_BPS / totalBps;
        toLiquidator = held - toInsurance;
        repayment = collateralManager.valueOf(asset, held) * BPS / (BPS + totalBps);
    }

    /// @dev Principal plus interest already stored on the loan (call `_accrue` first to include interest up to now).
    function _storedDebt(address borrower) internal view returns (uint256) {
        return loans[borrower].principalOutstanding + loans[borrower].accruedInterestOutstanding;
    }

    /// @dev `cumulativeRate` brought up to now, using the rate that has applied since the last update.
    function _cumulativeRateNow() internal view returns (uint256) {
        return cumulativeRate + borrowRateBps() * 1e18 * (block.timestamp - lastRateUpdate) / (BPS * SECONDS_PER_YEAR);
    }

    /// @dev Must run before anything that changes utilisation, so each stretch of time is charged at the rate that was in force.
    function _updateRate() internal {
        cumulativeRate = _cumulativeRateNow();
        lastRateUpdate = block.timestamp;
    }

    /// @dev Interest earned on the principal since the loan was last updated (simple interest, accrued every second at the utilisation-based rate).
    function _interestSince(Loan storage loan) internal view returns (uint256) {
        if (loan.principalOutstanding == 0) return 0;
        return loan.principalOutstanding * (_cumulativeRateNow() - loan.rateSnapshot) / 1e18;
    }

    /// @dev Stores the interest earned so far on the loan and restarts its clock.
    function _accrue(address borrower) internal {
        _updateRate();
        Loan storage loan = loans[borrower];
        loan.accruedInterestOutstanding += _interestSince(loan);
        loan.rateSnapshot = cumulativeRate;
    }

    /// @dev Shared repayment: interest is paid first, then principal. The lenders' 75% of the interest paid becomes lender assets, so the cTSH price rises now and not before.
    function _repay(uint256 amount) internal {
        _accrue(msg.sender);
        Loan storage loan = loans[msg.sender];
        uint256 debt = loan.principalOutstanding + loan.accruedInterestOutstanding;
        if (amount > debt) amount = debt;
        require(amount > 0, "NOTHING_TO_REPAY");
        trackedCash += amount;
        ntzs.safeTransferFrom(msg.sender, address(this), amount);
        (uint256 interestPaid, uint256 principalPaid) = _applyRepayment(msg.sender, amount);
        emit Repaid(msg.sender, interestPaid, principalPaid);
    }

    /// @dev Books `amount` against a loan (interest first) and reduces principal lent out. Of the interest paid, 20% goes to the protocol reserve and 5% to the insurance fund; the rest stays in the pool as lender assets. The caller has already moved the nTZS in.
    function _applyRepayment(address borrower, uint256 amount)
        internal
        returns (uint256 interestPaid, uint256 principalPaid)
    {
        Loan storage loan = loans[borrower];
        interestPaid = amount < loan.accruedInterestOutstanding ? amount : loan.accruedInterestOutstanding;
        principalPaid = amount - interestPaid;
        reserveBalance += interestPaid * RESERVE_INTEREST_BPS / BPS;
        insuranceBalance += interestPaid * INSURANCE_INTEREST_BPS / BPS;
        loan.accruedInterestOutstanding -= interestPaid;
        loan.principalOutstanding -= principalPaid;
        totalBorrowedPrincipal -= principalPaid;
    }

    /// @dev When a borrower has no collateral left but still owes money, the unpaid principal is written off and unpaid interest is forgiven. The insurance fund covers the principal first (so lenders lose nothing up to the size of the fund); lenders bear the rest and the cTSH price falls by that part.
    function _writeOffIfBad(address borrower) internal {
        Loan storage loan = loans[borrower];
        uint256 principal = loan.principalOutstanding;
        uint256 interest = loan.accruedInterestOutstanding;
        if (principal + interest == 0 || collateralManager.hasCollateral(borrower)) return;
        uint256 covered = principal < insuranceBalance ? principal : insuranceBalance;
        insuranceBalance -= covered;
        insuranceLossesCovered += covered;
        totalBorrowedPrincipal -= principal;
        delete loans[borrower];
        emit BadDebtWrittenOff(borrower, principal, interest, covered);
    }
}
