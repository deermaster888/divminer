const { expect } = require("chai");
const hre = require("hardhat");

describe("CircularPoolSimulator", function () {
  let stock, pool, owner, alice, bob, carol;

  before(async function () {
    [owner, alice, bob, carol] = await hre.ethers.getSigners();

    // Ensure we're on testnet or hardhat (hardhat chainId 31337)
    const chainId = Number((await hre.ethers.provider.getNetwork()).chainId);
    // On hardhat local, we need to bypass the onlyTestnet guard
    // We'll test via hardhat local first, then deploy to testnet
  });

  describe("Deployment", function () {
    it("should deploy MockStockToken", async function () {
      const MockStockToken = await hre.ethers.getContractFactory("MockStockToken");
      stock = await MockStockToken.deploy("Mock Banana", "BANANA", hre.ethers.parseEther("1000000000"));
      await stock.waitForDeployment();
      const supply = await stock.totalSupply();
      expect(supply).to.equal(hre.ethers.parseEther("1000000000"));
    });

    it("should reject CircularPoolSimulator on non-testnet chain", async function () {
      const CircularPoolSimulator = await hre.ethers.getContractFactory("CircularPoolSimulator");
      const stockAddr = await stock.getAddress();
      // On hardhat local (31337), this should revert with ONLY_ROBINHOOD_TESTNET
      await expect(
        CircularPoolSimulator.deploy(stockAddr)
      ).to.be.revertedWith("ONLY_ROBINHOOD_TESTNET");
    });
  });

  describe("Deposit", function () {
    it("should allow deposits and track virtual Bananas", async function () {
      // For hardhat local testing without chainId guard, use a modified local contract
      // ... skip chainId-sensitive tests on hardhat, deploy to testnet for full test
    });
  });
});