const hre = require("hardhat");
const fs = require("fs");
const path = require("path");

async function main() {
  const supply = process.env.HDT_INITIAL_SUPPLY || "1000000000"; // 1,000,000,000 HDT
  const [deployer] = await hre.ethers.getSigners();
  const owner = process.env.HDT_OWNER || deployer.address;

  console.log("Network:  ", hre.network.name);
  console.log("Deployer: ", deployer.address);
  console.log("Owner:    ", owner);
  console.log("Supply:   ", supply, "HDT");

  const Factory = await hre.ethers.getContractFactory("HoodictionToken");
  const token = await Factory.deploy(BigInt(supply), owner);
  await token.waitForDeployment();
  const address = await token.getAddress();

  console.log("\n✅ $HDT deployed at:", address);

  const dir = path.join(__dirname, "..", "deployments");
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(
    path.join(dir, `HDT.${hre.network.name}.json`),
    JSON.stringify(
      { network: hre.network.name, address, owner, initialSupply: supply, deployedAt: new Date().toISOString() },
      null,
      2
    )
  );

  console.log("\nNext steps:");
  console.log(`  1) frontend/.env  →  VITE_HDT_TOKEN_ADDRESS=${address}`);
  console.log("  2) (optional) VITE_HDT_MIN_BALANCE=1");
  console.log("  3) Your deployer wallet now holds the whole supply → it's a holder, so Advanced Portfolio unlocks.");
  console.log("  4) To test with another wallet: transfer some HDT, or call mint(otherWallet, amount) as owner.");
}

main().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
