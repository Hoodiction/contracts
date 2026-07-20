// Standalone ABI export (run after `npm run compile`) in case you want the ABI
// without deploying. Copies the ABI into backend/ and frontend/.
const hre = require("hardhat");
const fs = require("fs");
const path = require("path");

async function main() {
  const artifact = await hre.artifacts.readArtifact("HoodictionMarket");
  const targets = [
    path.join(__dirname, "..", "..", "backend", "src", "abi"),
    path.join(__dirname, "..", "..", "frontend", "src", "abi"),
  ];
  for (const dir of targets) {
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(
      path.join(dir, "HoodictionMarket.json"),
      JSON.stringify({ address: "", abi: artifact.abi }, null, 2)
    );
    console.log("Wrote ABI ->", dir);
  }
}

main().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
