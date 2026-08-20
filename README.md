# divminer — Circular Pool Simulator

Hypothetical reconstruction of Banana Miner mechanics on Robinhood Chain (testnet 46630).

**This is an economic simulation — not an investment product. All tokens are valueless mocks.**

## Mechanics

- **deposit(amount)** → pay 1% fee, receive virtual Bananas (non-transferable)
- **compound()** → accrue pending rewards into virtual Bananas (increases future liabilities)
- **eat()** → claim pending rewards from the common pool (consumes depositor assets)

Key property: compounding increases liabilities without bringing new assets into the contract; claims consume assets originally supplied by depositors.

## Project Structure

```
├── contracts/
│   ├── MockStockToken.sol          — valueless test ERC-20
│   └── CircularPoolSimulator.sol   — Grow/Eat pool (chainId 46630 guard)
├── scripts/deploy.cjs              — deploy to Hardhat local or RH testnet
├── simulation/engine.py            — Monte Carlo engine (8 experiments × 210 days)
├── dashboard/index.html            — live charts + solvency dashboard
├── results/experiments.json        — daily snapshot data
└── hardhat.config.cjs
```

## Quick Start

```bash
# Install deps
npm install

# Compile contracts
npx hardhat compile

# Local simulation
npx hardhat node                    # start local chain
npx hardhat run scripts/deploy.cjs --network localhost  # deploy

# Run Monte Carlo experiments
python3 simulation/engine.py

# View dashboard
python3 -m http.server 8765
open http://localhost:8765/dashboard/index.html
```

## 8 Experiments

| # | Scenario | Description |
|---|----------|-------------|
| 1 | Growth | Deposits grow 20% weekly |
| 2 | Flat | Deposits remain flat |
| 3 | Decline | Deposits decline 10% weekly |
| 4 | Bank run | 30% claim simultaneously (day 90) |
| 5 | No deposits | No new deposits after day 60 |
| 6 | Price drop | Stock price falls 40% (day 90) |
| 7 | Split | Small group compounds, rest claim |
| 8 | Referral stop | Referral boom stops day 90 |

**Critical graph:** Pool Assets ÷ Outstanding Claims — when this falls below 1.0, the system is economically insolvent.

## Testnet Deployment

1. Fund your wallet via [Robinhood Faucet](https://faucet.testnet.chain.robinhood.com/)
2. Copy `.env.example` to `.env` and add your `PRIVATE_KEY`
3. Re-enable the `onlyTestnet` modifier in `CircularPoolSimulator.sol`
4. Deploy: `npx hardhat run scripts/deploy.cjs --network robinhoodTestnet`

## Safety

- Deploy ONLY on Robinhood testnet (chainId 46630)
- Uses unmistakably valueless mock tokens
- Does not accept canonical Robinhood Stock Tokens
- Does not advertise APY or investment returns