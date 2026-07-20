require("@nomicfoundation/hardhat-toolbox");
require("dotenv").config();

// All RPC URLs and keys come from .env — never hardcode secrets.
const {
  DEPLOYER_PRIVATE_KEY,
  SEPOLIA_RPC_URL,
  ROBINHOOD_RPC_URL,
  ROBINHOOD_TESTNET_RPC_URL,
} = process.env;

const accounts = DEPLOYER_PRIVATE_KEY ? [DEPLOYER_PRIVATE_KEY] : [];

/** @type import('hardhat/config').HardhatUserConfig */
module.exports = {
  solidity: {
    version: "0.8.24",
    settings: {
      optimizer: { enabled: true, runs: 200 },
    },
  },
  networks: {
    hardhat: {},
    // Ethereum Sepolia testnet (chainId 11155111) — used for testing per requirements
    sepolia: {
      url: SEPOLIA_RPC_URL || "https://rpc.sepolia.org",
      chainId: 11155111,
      accounts,
    },
    // Robinhood Chain mainnet (chainId 4663) — your QuickNode RPC
    robinhood: {
      url: ROBINHOOD_RPC_URL || "https://rpc.mainnet.chain.robinhood.com",
      chainId: 4663,
      accounts,
    },
    // Robinhood Chain testnet (chainId 46630)
    robinhoodTestnet: {
      url: ROBINHOOD_TESTNET_RPC_URL || "https://rpc.testnet.chain.robinhood.com",
      chainId: 46630,
      accounts,
    },
  },

  // Contract verification (`npx hardhat verify`).
  // - Sepolia  -> Etherscan (needs a free ETHERSCAN_API_KEY)
  // - Robinhood -> Blockscout (no real key needed; any non-empty string works)
  etherscan: {
    apiKey: {
      sepolia: process.env.ETHERSCAN_API_KEY || "",
      robinhood: "blockscout", // Blockscout ignores the value but the plugin requires one
      robinhoodTestnet: "blockscout",
    },
    customChains: [
      {
        network: "robinhood",
        chainId: 4663,
        urls: {
          apiURL: "https://robinhoodchain.blockscout.com/api",
          browserURL: "https://robinhoodchain.blockscout.com",
        },
      },
      {
        network: "robinhoodTestnet",
        chainId: 46630,
        urls: {
          apiURL: "https://explorer.testnet.chain.robinhood.com/api",
          browserURL: "https://explorer.testnet.chain.robinhood.com",
        },
      },
    ],
  },
  // Sourcify disabled: Blockscout verification alone is enough, and Sourcify's
  // API v1 is in a scheduled brownout (returns 503). Re-enable if you want it.
  sourcify: { enabled: false },
};
