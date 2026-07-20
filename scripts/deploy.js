const hre = require("hardhat");
const fs = require("fs");
const path = require("path");

async function main() {
  const treasury = process.env.TREASURY_ADDRESS;
  const resolver = process.env.RESOLVER_ADDRESS || treasury;
  const feeBps = parseInt(process.env.FEE_BPS || "200", 10);

  if (!treasury) throw new Error("TREASURY_ADDRESS missing in .env");

  const [deployer] = await hre.ethers.getSigners();
  console.log("Network:      ", hre.network.name);
  console.log("Deployer:     ", deployer.address);
  console.log("Treasury:     ", treasury);
  console.log("Resolver:     ", resolver);
  console.log("Fee (bps):    ", feeBps);

  const Factory = await hre.ethers.getContractFactory("HoodictionMarket");
  const contract = await Factory.deploy(treasury, resolver, feeBps);
  await contract.waitForDeployment();

  const address = await contract.getAddress();
  console.log("\n✅ HoodictionMarket deployed at:", address);

  // Persist the deployed address + ABI so backend & frontend can pick it up.
  const artifact = await hre.artifacts.readArtifact("HoodictionMarket");
  const out = {
    network: hre.network.name,
    chainId: Number((await hre.ethers.provider.getNetwork()).chainId),
    address,
    treasury,
    resolver,
    feeBps,
    deployedAt: new Date().toISOString(),
  };

  const deploymentsDir = path.join(__dirname, "..", "deployments");
  fs.mkdirSync(deploymentsDir, { recursive: true });
  fs.writeFileSync(
    path.join(deploymentsDir, `${hre.network.name}.json`),
    JSON.stringify(out, null, 2)
  );

  // Export ABI to backend and frontend so they stay in sync.
  const abiTargets = [
    path.join(__dirname, "..", "..", "backend", "src", "abi"),
    path.join(__dirname, "..", "..", "frontend", "src", "abi"),
  ];
  for (const dir of abiTargets) {
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(
      path.join(dir, "HoodictionMarket.json"),
      JSON.stringify({ address, abi: artifact.abi }, null, 2)
    );
  }

  console.log("📦 Wrote deployment info + ABI to backend/ and frontend/");
  console.log("\nNext steps:");
  console.log(`  1) Put ${address} into backend/.env (CONTRACT_ADDRESS) and frontend/.env (VITE_CONTRACT_ADDRESS)`);
  console.log("  2) Restart backend & frontend");
}

main().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
