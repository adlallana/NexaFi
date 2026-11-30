// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title PriceOracle
/// @notice DEMO PRICE feed: a mock oracle where the demo admin types in the nTZS price of each share token (per 1e18 units, 18 decimals). Not a real market price.
/// A single update may move an existing price by at most 50% up or down. A move of 25% or more (up or down) is accepted but FREEZES that asset: borrowing, collateral withdrawals and liquidations touching it stay blocked until the admin reviews the new price and calls `resume`.
contract PriceOracle is Ownable {
    constructor() Ownable(msg.sender) {}

    /// @notice Largest move allowed in one update, as a share of the current price: 50%.
    uint256 public constant MAX_PRICE_CHANGE_BPS = 5_000;
    /// @notice A move this large (25%) or larger freezes the asset until the admin resumes it.
    uint256 public constant FREEZE_CHANGE_BPS = 2_500;
    /// @notice True while an asset is frozen after a large price move.
    mapping(address => bool) public frozen;
    /// @notice Demo nTZS price of each asset, scaled by 1e18.
    mapping(address => uint256) public priceInNtzs;
    /// @notice Emitted when a large price move freezes an asset.
    event AssetFrozen(address indexed asset, uint256 oldPrice, uint256 newPrice);
    /// @notice Emitted when the admin lifts a freeze.
    event AssetResumed(address indexed asset);
    /// @notice Emitted whenever a demo price is updated.
    event PriceUpdated(address indexed asset, uint256 newPriceInNtzs);

    /// @notice Sets the demo nTZS price of `asset`.
    /// @param asset Token address.
    /// @param newPriceInNtzs Price per whole token, 1e18 scaled.
    function setPrice(address asset, uint256 newPriceInNtzs) external onlyOwner {
        require(newPriceInNtzs > 0, "ZERO_PRICE");
        uint256 oldPrice = priceInNtzs[asset];
        if (oldPrice != 0) {
            uint256 change = newPriceInNtzs > oldPrice ? newPriceInNtzs - oldPrice : oldPrice - newPriceInNtzs;
            require(change * 10_000 <= oldPrice * MAX_PRICE_CHANGE_BPS, "PRICE_CHANGE_TOO_LARGE");
            if (change * 10_000 >= oldPrice * FREEZE_CHANGE_BPS && !frozen[asset]) {
                frozen[asset] = true;
                emit AssetFrozen(asset, oldPrice, newPriceInNtzs);
            }
        }
        priceInNtzs[asset] = newPriceInNtzs;
        emit PriceUpdated(asset, newPriceInNtzs);
    }

    /// @notice Lifts the freeze on `asset` after the admin has checked its price.
    function resume(address asset) external onlyOwner {
        require(frozen[asset], "NOT_FROZEN");
        frozen[asset] = false;
        emit AssetResumed(asset);
    }

    /// @notice Returns the demo price of `asset`, reverting if unset.
    function getPrice(address asset) external view returns (uint256 price) {
        price = priceInNtzs[asset];
        require(price > 0, "PRICE_NOT_SET");
    }
}
