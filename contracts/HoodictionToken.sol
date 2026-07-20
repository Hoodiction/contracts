// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title HoodictionToken ($HDT)
 * @notice Standard ERC20 utility token for Hoodiction Market — TESTNET use.
 *         On mainnet you'll launch $HDT via a launchpad (Flap / Noxa / Clanker);
 *         this contract is just so you can test the holder-gated features
 *         (Advanced Portfolio, and later AI features) on Sepolia / testnet.
 *
 * 18 decimals. Fixed initial supply minted to the owner, plus an owner-only
 * `mint()` for convenience so you can top up test wallets.
 */
contract HoodictionToken is ERC20, Ownable {
    /**
     * @param initialSupply Whole-token amount minted to `initialOwner` at deploy
     *        (e.g. 1000000000 = 1,000,000,000 HDT). Decimals are added automatically.
     * @param initialOwner  Receives the supply and owns the contract.
     */
    constructor(uint256 initialSupply, address initialOwner)
        ERC20("Hoodiction", "HDT")
        Ownable(initialOwner)
    {
        require(initialOwner != address(0), "owner=0");
        _mint(initialOwner, initialSupply * 10 ** decimals());
    }

    /// @notice Testnet helper: owner can mint more tokens (whole-token amount) to any address.
    function mint(address to, uint256 amountWhole) external onlyOwner {
        _mint(to, amountWhole * 10 ** decimals());
    }
}
