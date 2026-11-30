// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title MockERC20
/// @notice OpenZeppelin ERC-20 standing in for nTZS and the CRDB and NMB share tokens on Base Sepolia; only the deployer (the demo admin) can mint.
contract MockERC20 is ERC20, Ownable {
    /// @param tokenName Token name.
    /// @param tokenSymbol Token ticker.
    constructor(string memory tokenName, string memory tokenSymbol) ERC20(tokenName, tokenSymbol) Ownable(msg.sender) {}

    /// @notice Mints `amount` to `to`; owner only.
    /// @param to Recipient.
    /// @param amount Token amount (18 decimals).
    function mint(address to, uint256 amount) external onlyOwner {
        _mint(to, amount);
    }
}
