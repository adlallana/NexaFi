// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {PriceOracle} from "./PriceOracle.sol";

/// @title CollateralManager
/// @notice Custodies borrower collateral (mock CRDB and NMB shares only), values it with the demo price feed and applies one fixed borrow ratio and one fixed liquidation threshold.
contract CollateralManager is Initializable, OwnableUpgradeable, UUPSUpgradeable {
    using SafeERC20 for IERC20;

    uint256 public constant BPS = 10_000;
    /// @notice The one fixed collateral ratio: a borrower may borrow up to 60% of the collateral value.
    uint256 public constant LOAN_TO_VALUE_BPS = 6_000;
    /// @notice A loan becomes liquidatable once its debt exceeds 75% of its collateral value.
    uint256 public constant LIQUIDATION_THRESHOLD_BPS = 7_500;

    /// @notice Demo price feed (the oracle proxy).
    PriceOracle public priceOracle;
    /// @notice Mock CRDB share token.
    IERC20 public crdb;
    /// @notice Mock NMB share token.
    IERC20 public nmb;
    /// @notice The LendingPool, the only account allowed to lock and release collateral; set once by the demo admin.
    address public lendingPool;
    /// @notice Collateral balance by borrower then asset.
    mapping(address => mapping(address => uint256)) public collateralBalances;

    /// @notice Emitted when collateral is locked.
    event CollateralDeposited(address indexed borrower, address indexed asset, uint256 amount);
    /// @notice Emitted when collateral is released to its owner.
    event CollateralWithdrawn(address indexed borrower, address indexed asset, uint256 amount);
    /// @notice Emitted when collateral is seized by a liquidator.
    event CollateralSeized(
        address indexed borrower,
        address indexed liquidator,
        address indexed asset,
        uint256 toLiquidator,
        uint256 toInsurance
    );

    /// @dev Locks the logic contract itself; only the proxy can be initialised.
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /// @notice Sets up the proxy; callable once.
    /// @param admin The demo admin, who owns this contract and can upgrade it.
    /// @param oracle Demo price feed.
    /// @param crdbToken Mock CRDB share token.
    /// @param nmbToken Mock NMB share token.
    function initialize(address admin, PriceOracle oracle, IERC20 crdbToken, IERC20 nmbToken) external initializer {
        __Ownable_init(admin);
        // __UUPSUpgradeable_init();
        require(
            address(oracle) != address(0) && address(crdbToken) != address(0) && address(nmbToken) != address(0),
            "ZERO_ADDRESS"
        );
        priceOracle = oracle;
        crdb = crdbToken;
        nmb = nmbToken;
    }

    /// @dev Only the owner may switch the proxy to new logic.
    function _authorizeUpgrade(address) internal override onlyOwner {}

    /// @notice Sets the LendingPool once; demo admin only.
    function setLendingPool(address pool) external onlyOwner {
        require(lendingPool == address(0) && pool != address(0), "POOL_NOT_SETTABLE");
        lendingPool = pool;
    }

    /// @notice True for the two accepted collateral tokens.
    function isSupported(address asset) public view returns (bool) {
        return asset == address(crdb) || asset == address(nmb);
    }

    /// @notice True if the borrower holds any collateral asset whose price is frozen after a large move.
    function hasFrozenCollateral(address borrower) public view returns (bool) {
        return (collateralBalances[borrower][address(crdb)] > 0 && priceOracle.frozen(address(crdb)))
            || (collateralBalances[borrower][address(nmb)] > 0 && priceOracle.frozen(address(nmb)));
    }

    /// @notice Locks `amount` of `asset` from `borrower` (who approved this contract); LendingPool only.
    function depositCollateral(address borrower, address asset, uint256 amount) external {
        require(msg.sender == lendingPool, "ONLY_POOL");
        require(isSupported(asset) && amount > 0, "BAD_DEPOSIT");
        // forge-lint: disable-next-line(arbitrary-send-erc20) -- only the LendingPool can call this, and it always passes the borrower that called it.
        IERC20(asset).safeTransferFrom(borrower, address(this), amount);
        collateralBalances[borrower][asset] += amount;
        emit CollateralDeposited(borrower, asset, amount);
    }

    /// @notice Returns collateral to `borrower`; LendingPool only, which then checks the loan stays covered.
    function releaseCollateral(address borrower, address asset, uint256 amount) external {
        require(msg.sender == lendingPool, "ONLY_POOL");
        collateralBalances[borrower][asset] -= amount;
        IERC20(asset).safeTransfer(borrower, amount);
        emit CollateralWithdrawn(borrower, asset, amount);
    }

    /// @notice Collateral tokens kept for the protocol insurance fund (the 3% of liquidations), by asset. Tracked only; no wallet receives it.
    mapping(address => uint256) public insuranceCollateral;

    /// @notice Hands collateral to a liquidator and sets aside the insurance share; LendingPool only, which has already checked the loan is liquidatable and collected the repayment.
    function seizeCollateral(
        address borrower,
        address asset,
        uint256 toLiquidator,
        uint256 toInsurance,
        address liquidator
    ) external {
        require(msg.sender == lendingPool, "ONLY_POOL");
        collateralBalances[borrower][asset] -= toLiquidator + toInsurance;
        insuranceCollateral[asset] += toInsurance;
        IERC20(asset).safeTransfer(liquidator, toLiquidator);
        emit CollateralSeized(borrower, liquidator, asset, toLiquidator, toInsurance);
    }

    /// @notice Demo nTZS value of `amount` of `asset`.
    function valueOf(address asset, uint256 amount) public view returns (uint256) {
        return amount * priceOracle.getPrice(asset) / 1e18;
    }

    /// @notice Amount of `asset` worth `nTZSValue` at the demo price.
    function quoteAmount(address asset, uint256 nTZSValue) public view returns (uint256) {
        return nTZSValue * 1e18 / priceOracle.getPrice(asset);
    }

    /// @notice True while the borrower still has any collateral locked.
    function hasCollateral(address borrower) external view returns (bool) {
        return collateralBalances[borrower][address(crdb)] > 0 || collateralBalances[borrower][address(nmb)] > 0;
    }

    /// @notice Total demo nTZS value of a borrower's collateral.
    function getCollateralValue(address borrower) public view returns (uint256 totalValue) {
        totalValue = valueOf(address(crdb), collateralBalances[borrower][address(crdb)])
            + valueOf(address(nmb), collateralBalances[borrower][address(nmb)]);
    }

    /// @notice Debt level above which the loan can be liquidated (collateral value x liquidation threshold).
    function getLiquidationValue(address borrower) public view returns (uint256) {
        return getCollateralValue(borrower) * LIQUIDATION_THRESHOLD_BPS / BPS;
    }

    /// @notice Maximum nTZS debt the collateral supports (value x fixed ratio).
    function getBorrowCapacity(address borrower) public view returns (uint256) {
        return getCollateralValue(borrower) * LOAN_TO_VALUE_BPS / BPS;
    }
}
