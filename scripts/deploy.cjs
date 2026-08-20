const hre = require("hardhat");
const fs = require("fs");

async function main() {
  const [deployer] = await hre.ethers.getSigners();
  const chainId = Number((await hre.ethers.provider.getNetwork()).chainId);
  console.log("Deploying with:", deployer.address);
  console.log("Network chainId:", chainId);
  if (chainId !== 46630) {
    console.warn("⚠ WARNING: chainId is not 46630 (testnet)");
  }
  console.log("");

  // 1. Deploy Mock Stock Token
  console.log("--- Deploying MockStockToken ---");
  const MockStockToken = await hre.ethers.getContractFactory("MockStockToken");
  const stock = await MockStockToken.deploy(
    "Mock Banana Inc.",
    "BANANA",
    hre.ethers.parseEther("1000000000")
  );
  await stock.waitForDeployment();
  const stockAddr = await stock.getAddress();
  console.log("MockStockToken:", stockAddr);

  // 2. Deploy Circular Pool Simulator
  console.log("\n--- Deploying CircularPoolSimulator ---");
  const CircularPoolSimulator = await hre.ethers.getContractFactory("CircularPoolSimulator");
  const pool = await CircularPoolSimulator.deploy(stockAddr);
  await pool.waitForDeployment();
  const poolAddr = await pool.getAddress();
  console.log("CircularPoolSimulator:", poolAddr);

  const deployment = {
    chainId,
    network: "robinhoodTestnet",
    deployer: deployer.address,
    mockStockToken: stockAddr,
    circularPoolSimulator: poolAddr,
    deployedAt: new Date().toISOString(),
  };
  fs.writeFileSync("deployment.json", JSON.stringify(deployment, null, 2));
  console.log("\n✅ Deployment written to deployment.json");
  console.log(JSON.stringify(deployment, null, 2));
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});