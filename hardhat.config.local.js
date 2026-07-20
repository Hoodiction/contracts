// LOCAL-ONLY config for offline compilation/testing in sandboxes where the
// solc download host is blocked. Uses the bundled solc from node_modules.
// Run with: npx hardhat test --config hardhat.config.local.js
const { subtask } = require("hardhat/config");
const {
  TASK_COMPILE_SOLIDITY_GET_SOLC_BUILD,
} = require("hardhat/builtin-tasks/task-names");
const path = require("path");

subtask(TASK_COMPILE_SOLIDITY_GET_SOLC_BUILD, async (args, hre, runSuper) => {
  if (args.solcVersion === "0.8.24") {
    return {
      compilerPath: path.resolve(__dirname, "node_modules/solc/soljson.js"),
      isSolcJs: true,
      version: "0.8.24",
      longVersion: "0.8.24+commit.e11b9ed9.Emscripten.clang",
    };
  }
  return runSuper();
});

const base = require("./hardhat.config.js");
module.exports = base;
