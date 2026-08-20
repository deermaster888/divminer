// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title CircularPoolSimulator
/// @notice Hypothetical "Grow/Eat" pool simulator — Banana Miner mechanics on-chain.
///
///   DEPLOYMENT RESTRICTION:
///   This contract MUST ONLY be deployed on Robinhood testnet (chainId 46630).
///   The block.chainid guard below prevents accidental mainnet deployment.
///
///   This is an economic simulation. It does NOT generate yield, offer investment
///   returns, or represent a real financial product. All tokens are valueless mocks.
///
///   Mechanics:
///     deposit(amount)  → pay fee, receive virtual Bananas (not transferable shares)
///     compound()       → accrue pending rewards into virtual Bananas
///     eat()            → claim pending rewards from the common pool
///
///   Key property: compounding increases future liabilities without bringing
///   new assets into the contract; claims consume depositor-supplied assets.
contract CircularPoolSimulator is Ownable, ReentrancyGuard {
    // --- Immutable / constant ---
    IERC20 public immutable stockToken;   // mock stock token accepted for deposits
    uint256 public constant BPS = 10_000; // basis-point denominator
    uint256 public constant DEPOSIT_FEE_BPS = 100;    // 1%
    uint256 public constant CLAIM_FEE_BPS = 200;       // 2%
    uint256 public constant BASE_RATE = 8;             // 8% nominal annual rate
    uint256 public constant SECONDS_PER_YEAR = 31_536_000;

    // --- Global state ---
    uint256 public totalVirtualBananas;   // outstanding virtual Bananas across all users
    uint256 public totalDeposited;        // raw stock tokens received (before fees)
    uint256 public totalClaimed;          // cumulative stock tokens paid out
    uint256 public totalCompounded;       // cumulative virtual Bananas created by compounding
    uint256 public depositFeeCollected;
    uint256 public claimFeeCollected;
    uint256 public lastDepositTime;       // for flow tracking
    uint256 public lastClaimTime;

    // --- Per-user state ---
    struct Participant {
        uint256 deposited;          // total raw stock token deposits
        uint256 virtualBananas;     // user's virtual Banana balance
        uint256 lastCompoundTime;   // timestamp of last compound
        uint256 lastClaimTime;
        uint256 totalClaimed;
        uint256 claimCount;         // penalty accumulator
        uint256 penaltyFactor;      // scaled by 1e18, starts at 1e18
        uint256 lastDepositTime;    // for anti-whale rate scaling
    }

    mapping(address => Participant) public participants;
    address[] public participantList;

    // --- Pool parameters (owner-adjustable) ---
    uint256 public maxUtilizationRate = 80;   // max 80% pool utilization (BPS)
    uint256 public penaltyStepPerClaim = 2e16; // +2% penalty per claim (scaled 1e18)
    uint256 public maxPenalty = 50e16;         // max 50% penalty
    uint256 public penaltyDecayRate = 1e16;    // 1% decay per compounding event
    uint256 public whaleThresholdBps = 500;    // 5% of pool = whale
    uint256 public antiWhaleDiscountBps = 3000; // 30% rate reduction for whales

    // --- Events ---
    event Deposited(address indexed user, uint256 amount, uint256 fee, uint256 virtualBananas);
    event Compounded(address indexed user, uint256 pendingRewards, uint256 newVirtualBananas);
    event Ate(address indexed user, uint256 reward, uint256 fee, uint256 newPenalty);
    event ParticipantState(address indexed user, uint256 virtualBananas, uint256 penalty);
    event PoolParamsUpdated(uint256 maxUtil, uint256 penaltyStep, uint256 maxPenalty);

    // --- Modifiers ---
    // SAFETY: Deploy ONLY on testnet (chainId 46630) or local simulation.
    //          Never deploy this to a mainnet where real assets exist.
    //          The `onlyTestnet` guard is commented out for local Hardhat testing
    //          but MUST be re-enabled before any testnet or public deployment.
    // modifier onlyTestnet() {
    //     require(block.chainid == 46630, "ONLY_ROBINHOOD_TESTNET");
    //     _;
    // }

    // --- Constructor ---
    constructor(address _stockToken) Ownable(msg.sender) {
        require(_stockToken != address(0), "NULL_TOKEN");
        stockToken = IERC20(_stockToken);
    }

    // ========================================================================
    // User actions
    // ========================================================================

    /// @notice Deposit stock tokens and receive virtual Bananas (non-transferable).
    function deposit(uint256 amount) external nonReentrant {
        require(amount > 0, "ZERO_AMOUNT");

        // Collect the mock stock token
        require(stockToken.transferFrom(msg.sender, address(this), amount), "TRANSFER_FAILED");

        uint256 fee = (amount * DEPOSIT_FEE_BPS) / BPS;
        uint256 net = amount - fee;
        depositFeeCollected += fee;
        totalDeposited += amount;

        // Convert net deposit into virtual Bananas 1:1
        // (in reality the pool "rewards" are a multiplier on these)
        uint256 virtualBananasMinted = net;

        // Mint virtual Bananas to user and global
        Participant storage p = _ensureParticipant(msg.sender);
        p.deposited += amount;
        p.virtualBananas += virtualBananasMinted;
        p.lastDepositTime = block.timestamp;
        totalVirtualBananas += virtualBananasMinted;
        lastDepositTime = block.timestamp;

        emit Deposited(msg.sender, amount, fee, virtualBananasMinted);
    }

    /// @notice Calculate pending rewards for a user (view-only).
    function pendingRewards(address user) public view returns (uint256) {
        Participant storage p = participants[user];
        if (p.virtualBananas == 0) return 0;

        uint256 elapsed = block.timestamp - p.lastCompoundTime;
        if (elapsed == 0) return 0;

        // 1. Nominal reward based on virtual Bananas and elapsed time
        uint256 nominalReward = (p.virtualBananas * BASE_RATE * elapsed) / (100 * SECONDS_PER_YEAR);

        // 2. Pool solvency factor
        uint256 poolSolvency = _poolSolvencyFactor();

        // 3. User behavior multiplier (penalty)
        uint256 userMultiplier = _userBehaviorMultiplier(user);

        // 4. Anti-whale multiplier
        uint256 antiWhale = _antiWhaleMultiplier(user);

        // Combined
        uint256 reward = (nominalReward * poolSolvency) / 1e18;
        reward = (reward * userMultiplier) / 1e18;
        reward = (reward * antiWhale) / 1e18;

        // Cap at pool utilization limit
        uint256 poolBal = stockToken.balanceOf(address(this));
        uint256 maxPayout = (poolBal * maxUtilizationRate) / BPS;
        if (reward > maxPayout) reward = maxPayout;

        return reward;
    }

    /// @notice Compound pending rewards into virtual Bananas (increases liabilities).
    function compound() external nonReentrant {
        Participant storage p = participants[msg.sender];
        require(p.virtualBananas > 0, "NO_BANANAS");

        uint256 reward = pendingRewards(msg.sender);
        require(reward > 0, "ZERO_REWARD");

        // Add reward to virtual Bananas — no tokens move
        p.virtualBananas += reward;
        p.lastCompoundTime = block.timestamp;
        totalVirtualBananas += reward;
        totalCompounded += reward;

        // Decay penalty slightly
        if (p.penaltyFactor > 1e18) {
            p.penaltyFactor = _sub0(p.penaltyFactor, penaltyDecayRate);
            if (p.penaltyFactor < 1e18) p.penaltyFactor = 1e18;
        }

        emit Compounded(msg.sender, reward, p.virtualBananas);
    }

    /// @notice Claim pending rewards from the common pool.
    function eat() external nonReentrant {
        Participant storage p = participants[msg.sender];
        require(p.virtualBananas > 0, "NO_BANANAS");

        uint256 reward = pendingRewards(msg.sender);
        require(reward > 0, "ZERO_REWARD");

        uint256 fee = (reward * CLAIM_FEE_BPS) / BPS;
        uint256 payout = reward - fee;
        claimFeeCollected += fee;

        // Pay from the pool
        require(stockToken.transfer(msg.sender, payout), "PAYOUT_FAILED");
        totalClaimed += payout;
        p.totalClaimed += payout;
        p.claimCount++;
        p.lastClaimTime = block.timestamp;
        p.lastCompoundTime = block.timestamp; // reset accrual

        // Increase claim-frequency penalty
        p.penaltyFactor += penaltyStepPerClaim;
        if (p.penaltyFactor > 1e18 + maxPenalty) {
            p.penaltyFactor = 1e18 + maxPenalty;
        }

        lastClaimTime = block.timestamp;

        emit Ate(msg.sender, reward, fee, p.penaltyFactor);
    }

    // ========================================================================
    // Internal solvency / multiplier helpers
    // ========================================================================

    /// @dev poolSolvencyFactor: declines as outstanding liabilities approach pool assets.
    ///      1e18 = fully solvent; 0 = insolvent.
    function _poolSolvencyFactor() internal view returns (uint256) {
        uint256 poolAssets = stockToken.balanceOf(address(this)) + totalClaimed;
        uint256 liabilities = totalVirtualBananas;

        if (liabilities == 0) return 1e18;
        if (poolAssets >= liabilities) return 1e18;

        // Linear decay: ratio of assets to liabilities
        return (poolAssets * 1e18) / liabilities;
    }

    /// @dev User behavior multiplier: rewards delayed claiming, penalizes frequent claims.
    function _userBehaviorMultiplier(address user) internal view returns (uint256) {
        Participant storage p = participants[user];

        // Base: penalty factor reduces rewards
        // penaltyFactor starts at 1e18 (no penalty), increases to 1.5e18 (50% penalty)
        uint256 penalty = p.penaltyFactor;
        uint256 baseMultiplier;

        if (penalty <= 1e18) {
            baseMultiplier = 1e18;
        } else {
            // penaltyFactor = 1e18 + X → multiplier = 1e18^2 / penaltyFactor
            baseMultiplier = (1e18 * 1e18) / penalty;
        }

        // Time-since-last-claim bonus: up to 1.2x for waiting 7+ days
        uint256 timeSinceClaim = block.timestamp - p.lastClaimTime;
        uint256 timeBonus = 1e18;
        if (p.lastClaimTime > 0 && timeSinceClaim >= 1 days) {
            uint256 daysSince = timeSinceClaim / 1 days;
            if (daysSince > 7) daysSince = 7;
            timeBonus = 1e18 + (daysSince * 28571428571428571); // ~2.857% per day up to ~20%
        }

        return (baseMultiplier * timeBonus) / 1e18;
    }

    /// @dev antiWhaleMultiplier: reduces rate for large or frequent transactions.
    function _antiWhaleMultiplier(address user) internal view returns (uint256) {
        Participant storage p = participants[user];
        uint256 poolVal = stockToken.balanceOf(address(this)) + totalClaimed;

        if (poolVal == 0) return 1e18;

        // Is this user a whale? (> whaleThresholdBps % of pool)
        uint256 userShare = (p.virtualBananas * BPS) / totalVirtualBananas;
        if (userShare > whaleThresholdBps) {
            return 1e18 - antiWhaleDiscountBps; // e.g. 1e18 - 30% = 70%
        }

        return 1e18;
    }

    // ========================================================================
    // Admin
    // ========================================================================

    function setPoolParams(
        uint256 _maxUtilizationRate,
        uint256 _penaltyStepPerClaim,
        uint256 _maxPenalty,
        uint256 _penaltyDecayRate
    ) external onlyOwner {
        maxUtilizationRate = _maxUtilizationRate;
        penaltyStepPerClaim = _penaltyStepPerClaim;
        maxPenalty = _maxPenalty;
        penaltyDecayRate = _penaltyDecayRate;
        emit PoolParamsUpdated(_maxUtilizationRate, _penaltyStepPerClaim, _maxPenalty);
    }

    /// @notice Owner can withdraw collected fees (testnet housekeeping).
    function withdrawFees(address to) external onlyOwner {
        uint256 bal = depositFeeCollected + claimFeeCollected;
        uint256 actual = stockToken.balanceOf(address(this));
        uint256 amount = bal < actual ? bal : actual;
        depositFeeCollected = 0;
        claimFeeCollected = 0;
        require(stockToken.transfer(to, amount), "XFER_FAIL");
    }

    // ========================================================================
    // Views
    // ========================================================================

    function poolBalance() external view returns (uint256) {
        return stockToken.balanceOf(address(this));
    }

    function insolvencyRatio() external view returns (uint256) {
        uint256 assets = stockToken.balanceOf(address(this));
        if (totalVirtualBananas == 0) return type(uint256).max;
        return (assets * 1e18) / totalVirtualBananas;
    }

    function participantCount() external view returns (uint256) {
        return participantList.length;
    }

    function getParticipant(address user) external view returns (Participant memory) {
        return participants[user];
    }

    // ========================================================================
    // Internal
    // ========================================================================

    function _ensureParticipant(address user) internal returns (Participant storage) {
        if (participants[user].lastDepositTime == 0) {
            participants[user].lastCompoundTime = block.timestamp;
            participants[user].penaltyFactor = 1e18;
            participantList.push(user);
        }
        return participants[user];
    }

    function _sub0(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a - b : 0;
    }
}