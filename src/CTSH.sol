// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Burnable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title CTSH
/// @notice cTSH receipt token minted to nTZS lenders; its value in nTZS rises as borrowers pay interest into the pool.
contract CTSH is ERC20, ERC20Burnable, Ownable {
    /// @notice The only account allowed to mint (the LendingPool), set once by the demo admin.
    address public minter;

    constructor() ERC20("Receipt nTZS", "cTSH") Ownable(msg.sender) {}

    /// @notice Sets the minter once; demo admin only.
    /// @param newMinter The LendingPool.
    function setMinter(address newMinter) external onlyOwner {
        require(minter == address(0) && newMinter != address(0), "MINTER_NOT_SETTABLE");
        minter = newMinter;
    }

    /// @notice Mints cTSH to a lender; minter only.
    /// @param to Recipient lender.
    /// @param amount cTSH amount.
    function mint(address to, uint256 amount) external {
        require(msg.sender == minter, "NOT_MINTER");
        _mint(to, amount);
    }
}
