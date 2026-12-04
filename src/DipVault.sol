// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title DipVault - DipPilot's funds and strategy contract on Base Sepolia (chain 84532).
/// @notice Users deposit ETH once. The off-chain AI agent persists a dip-buying
///         strategy per user on-chain (trigger price + buy amount + written
///         rationale). DipPilotReactive watches PriceFeed posts; on each post a
///         callback reaches DipExecutor, which calls `recordPurchase`. The buy
///         decision itself is made here, where the strategy and the balance
///         actually live: buy only when the posted price is at or below the
///         AI-set trigger and the balance covers the buy amount. Every outcome,
///         buy or skip with its reason, is recorded on-chain.
/// @dev Honest scope note: on testnet a "buy" is an on-chain accounting record.
///      The buy amount moves from the user's available balance into the user's
///      recorded dip position (see `positions`); no DEX swap is performed.
///      The available balance stays withdrawable at any time.
contract DipVault {
    // ------------------------------------------------------------------ types

    struct Strategy {
        uint256 triggerPriceUsdCents; // buy when posted price <= this (USD cents)
        uint256 buyAmountWei; // ETH amount to spend per dip
        uint256 updatedAt;
        string rationale; // the AI's written reason, stored on-chain
    }

    struct PurchaseRecord {
        address user;
        uint256 priceUsdCents;
        uint256 amountWei;
        uint256 timestamp;
        uint256 dipId;
        bool bought;
    }

    // ----------------------------------------------------------------- errors

    error NotOwner(address caller);
    error NotAgent(address caller);
    error NotExecutor(address caller);
    error ZeroDeposit();
    error ZeroAddress();
    error ZeroAmount();
    error InsufficientBalance(uint256 requested, uint256 available);
    error TransferFailed(address to, uint256 amount);
    error Reentrant();

    // ----------------------------------------------------------------- events

    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event StrategySet(address indexed user, uint256 triggerPriceUsdCents, uint256 buyAmountWei, string rationale);
    event PurchaseMade(address indexed user, uint256 priceUsdCents, uint256 amountWei, uint256 dipId);
    event PurchaseSkipped(address indexed user, uint256 priceUsdCents, string reason);
    event ExecutorSet(address indexed executor);
    event AgentSet(address indexed agent);

    // ------------------------------------------------------------------ state

    address public immutable owner;
    /// @notice The AI agent wallet; the only address allowed to set strategies.
    address public agent;
    /// @notice The DipExecutor contract; the only caller of `recordPurchase`.
    address public executor;

    /// @notice Available (withdrawable) ETH balance per user.
    mapping(address => uint256) public balances;
    /// @notice Total ETH moved into recorded dip positions per user.
    mapping(address => uint256) public positions;

    mapping(address => Strategy) private _strategies;
    mapping(address => PurchaseRecord[]) private _history;

    /// @notice Global purchase counter; the first recorded outcome gets id 1.
    uint256 public nextDipId = 1;
    uint256 public totalDeposits;

    uint256 private _lock = 1;

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner(msg.sender);
        _;
    }

    modifier onlyAgent() {
        if (agent == address(0) || msg.sender != agent) revert NotAgent(msg.sender);
        _;
    }

    modifier onlyExecutor() {
        if (executor == address(0) || msg.sender != executor) revert NotExecutor(msg.sender);
        _;
    }

    modifier nonReentrant() {
        if (_lock != 1) revert Reentrant();
        _lock = 2;
        _;
        _lock = 1;
    }

    constructor(address agent_) {
        owner = msg.sender;
        agent = agent_ == address(0) ? msg.sender : agent_;
    }

    // -------------------------------------------------------------- admin

    function setAgent(address agent_) external onlyOwner {
        if (agent_ == address(0)) revert ZeroAddress();
        agent = agent_;
        emit AgentSet(agent_);
    }

    function setExecutor(address executor_) external onlyOwner {
        if (executor_ == address(0)) revert ZeroAddress();
        executor = executor_;
        emit ExecutorSet(executor_);
    }

    // -------------------------------------------------------------- strategy

    /// @notice Persist the AI's dip-buying strategy for `user`. Agent only.
    ///         The rationale string is stored and emitted verbatim, so anyone
    ///         can audit why the AI set this trigger later.
    function setStrategy(address user, uint256 triggerPriceUsdCents, uint256 buyAmountWei, string calldata rationale)
        external
        onlyAgent
    {
        if (user == address(0)) revert ZeroAddress();
        _strategies[user] = Strategy({
            triggerPriceUsdCents: triggerPriceUsdCents,
            buyAmountWei: buyAmountWei,
            updatedAt: block.timestamp,
            rationale: rationale
        });
        emit StrategySet(user, triggerPriceUsdCents, buyAmountWei, rationale);
    }

    function getStrategy(address user) external view returns (Strategy memory) {
        return _strategies[user];
    }

    // -------------------------------------------------------------- funds

    /// @notice Deposit ETH into the caller's available balance.
    function deposit() external payable returns (uint256 newBalance) {
        if (msg.value == 0) revert ZeroDeposit();
        totalDeposits++;
        balances[msg.sender] += msg.value;
        newBalance = balances[msg.sender];
        emit Deposited(msg.sender, msg.value);
    }

    /// @notice Plain transfers are credited to the sender's available balance.
    receive() external payable {
        balances[msg.sender] += msg.value;
    }

    /// @notice Withdraw any available balance at any time. Recorded dip
    ///         positions are accounting records and are not withdrawn here.
    function withdraw(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        uint256 bal = balances[msg.sender];
        if (amount > bal) revert InsufficientBalance(amount, bal);
        balances[msg.sender] = bal - amount;
        (bool ok,) = payable(msg.sender).call{value: amount}("");
        if (!ok) revert TransferFailed(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    function balanceOf(address user) external view returns (uint256) {
        return balances[user];
    }

    function positionOf(address user) external view returns (uint256) {
        return positions[user];
    }

    // -------------------------------------------------------------- purchase

    /// @notice Evaluate one posted price against `user`'s AI strategy and
    ///         record the outcome. Executor only (reached via the Reactive
    ///         callback). Never reverts for a business reason: a skip is
    ///         recorded with its reason instead.
    /// @return bought True when a purchase was recorded.
    function recordPurchase(address user, uint256 priceUsdCents) external onlyExecutor returns (bool bought) {
        uint256 dipId = nextDipId++;
        Strategy storage s = _strategies[user];

        if (s.buyAmountWei == 0) {
            _record(user, priceUsdCents, 0, dipId, false);
            emit PurchaseSkipped(user, priceUsdCents, "no active strategy");
            return false;
        }
        if (priceUsdCents > s.triggerPriceUsdCents) {
            _record(user, priceUsdCents, s.buyAmountWei, dipId, false);
            emit PurchaseSkipped(user, priceUsdCents, "price above trigger");
            return false;
        }
        if (balances[user] < s.buyAmountWei) {
            _record(user, priceUsdCents, s.buyAmountWei, dipId, false);
            emit PurchaseSkipped(user, priceUsdCents, "insufficient balance");
            return false;
        }

        balances[user] -= s.buyAmountWei;
        positions[user] += s.buyAmountWei;
        _record(user, priceUsdCents, s.buyAmountWei, dipId, true);
        emit PurchaseMade(user, priceUsdCents, s.buyAmountWei, dipId);
        return true;
    }

    function _record(address user, uint256 priceUsdCents, uint256 amountWei, uint256 dipId, bool bought) internal {
        _history[user].push(
            PurchaseRecord({
                user: user,
                priceUsdCents: priceUsdCents,
                amountWei: amountWei,
                timestamp: block.timestamp,
                dipId: dipId,
                bought: bought
            })
        );
    }

    // -------------------------------------------------------------- history

    function getHistory(address user) external view returns (PurchaseRecord[] memory) {
        return _history[user];
    }

    function historyCount(address user) external view returns (uint256) {
        return _history[user].length;
    }
}
