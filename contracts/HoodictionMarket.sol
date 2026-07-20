// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title HoodictionMarket (v2 — Dynamic Parimutuel Market)
 * @notice A Polymarket-style prediction market for crypto & stock price direction
 *         (UP/DOWN) on Robinhood Chain, using a constant-product AMM (FPMM) with
 *         VIRTUAL liquidity — so no operator seeding is required.
 *
 * How it works:
 *   - Each market starts with virtual reserves (reserveYes = reserveNo = L). This sets
 *     the opening price at 50/50 and controls price sensitivity. No real ETH backs L.
 *   - Users BUY outcome shares with ETH along the constant-product curve. Buying a side
 *     pushes its price up (toward $1), so buying the "obvious" side late is expensive and
 *     yields few shares — this closes the last-minute (last-look) exploit.
 *   - Users can SELL shares back to the curve any time before betting closes.
 *   - Prices are implied probabilities: priceYes = reserveNo/(reserveYes+reserveNo),
 *     and priceYes + priceNo = 1.
 *   - PAYOUT is pro-rata of the REAL collateral pot among the winning shares:
 *         payout = userWinningShares * pot / totalWinningShares
 *     Distributing only real ETH that exists makes the contract ALWAYS solvent.
 *
 * Invariant: reserveYes * reserveNo is preserved by buys and sells (constant product).
 */
contract HoodictionMarket is Ownable, ReentrancyGuard {
    // ----------------------------------------------------------------- Types
    enum Category { CRYPTO, STOCK }
    enum Timeframe { DAILY, WEEKLY, MONTHLY }
    enum Outcome { UNRESOLVED, YES, NO, CANCELLED }

    struct Market {
        uint256 id;
        string title;
        string asset;
        Category category;
        Timeframe timeframe;
        int256 openPrice; // scaled 1e8
        int256 closePrice; // scaled 1e8
        uint64 openTime;
        uint64 bettingDeadline; // trading (buy/sell) closes here
        uint64 resolveTime; // earliest resolution time
        uint256 reserveYes; // CPMM reserve (starts virtual = L)
        uint256 reserveNo;
        uint256 sharesYes; // total outstanding YES shares held by users
        uint256 sharesNo;
        uint256 pot; // real ETH collateral available for payout (wei)
        Outcome outcome;
        bool resolved;
    }

    // ------------------------------------------------------------- Storage
    Market[] private _markets;
    mapping(uint256 => mapping(address => uint256)) public balYes;
    mapping(uint256 => mapping(address => uint256)) public balNo;
    mapping(uint256 => mapping(address => bool)) public claimed;

    address public resolver;
    address public treasury;
    uint16 public feeBps; // trade fee (buy & sell), taken to treasury
    uint16 public constant MAX_FEE_BPS = 1000; // 10%
    uint256 public accumulatedFees;

    // Default virtual liquidity (in wei-scale share units). Higher = flatter curve
    // (less price impact); lower = sharper price moves. ~1 ETH is a sane default.
    uint256 public defaultVirtualLiquidity = 1 ether;

    // ------------------------------------------------------------- Events
    event MarketCreated(uint256 indexed id, string title, string asset, Category category, Timeframe timeframe, int256 openPrice, uint64 bettingDeadline, uint64 resolveTime, uint256 virtualLiquidity);
    event Bought(uint256 indexed id, address indexed user, bool isYes, uint256 ethIn, uint256 sharesOut);
    event Sold(uint256 indexed id, address indexed user, bool isYes, uint256 sharesIn, uint256 ethOut);
    event MarketResolved(uint256 indexed id, Outcome outcome, int256 closePrice, uint256 pot);
    event Redeemed(uint256 indexed id, address indexed user, uint256 payout);
    event MarketCancelled(uint256 indexed id);
    event ResolverUpdated(address indexed resolver);
    event TreasuryUpdated(address indexed treasury);
    event FeeUpdated(uint16 feeBps);
    event DefaultVirtualLiquidityUpdated(uint256 value);
    event FeesWithdrawn(address indexed to, uint256 amount);

    modifier onlyResolver() {
        require(msg.sender == resolver || msg.sender == owner(), "Not resolver");
        _;
    }

    constructor(address _treasury, address _resolver, uint16 _feeBps) Ownable(msg.sender) {
        require(_treasury != address(0), "treasury=0");
        require(_feeBps <= MAX_FEE_BPS, "fee too high");
        treasury = _treasury;
        resolver = _resolver;
        feeBps = _feeBps;
    }

    // ------------------------------------------------------------- Admin
    function setResolver(address _r) external onlyOwner { resolver = _r; emit ResolverUpdated(_r); }
    function setTreasury(address _t) external onlyOwner { require(_t != address(0), "treasury=0"); treasury = _t; emit TreasuryUpdated(_t); }
    function setFeeBps(uint16 _f) external onlyOwner { require(_f <= MAX_FEE_BPS, "fee too high"); feeBps = _f; emit FeeUpdated(_f); }
    function setDefaultVirtualLiquidity(uint256 v) external onlyOwner { require(v > 0, "L=0"); defaultVirtualLiquidity = v; emit DefaultVirtualLiquidityUpdated(v); }

    function createMarket(
        string calldata title,
        string calldata asset,
        Category category,
        Timeframe timeframe,
        int256 openPrice,
        uint64 openTime,
        uint64 bettingDeadline,
        uint64 resolveTime,
        uint256 virtualLiquidity
    ) external onlyOwner returns (uint256 id) {
        require(bettingDeadline > block.timestamp, "deadline past");
        require(resolveTime >= bettingDeadline, "resolve<deadline");
        uint256 L = virtualLiquidity == 0 ? defaultVirtualLiquidity : virtualLiquidity;
        require(L > 0, "L=0");

        id = _markets.length;
        _markets.push(Market({
            id: id, title: title, asset: asset, category: category, timeframe: timeframe,
            openPrice: openPrice, closePrice: 0, openTime: openTime,
            bettingDeadline: bettingDeadline, resolveTime: resolveTime,
            reserveYes: L, reserveNo: L, sharesYes: 0, sharesNo: 0, pot: 0,
            outcome: Outcome.UNRESOLVED, resolved: false
        }));
        emit MarketCreated(id, title, asset, category, timeframe, openPrice, bettingDeadline, resolveTime, L);
    }

    // ------------------------------------------------------------- Trading
    /// @notice Buy YES (up) or NO (down) shares with ETH along the CPMM curve.
    function buy(uint256 marketId, bool isYes, uint256 minSharesOut) external payable nonReentrant {
        Market storage m = _market(marketId);
        require(!m.resolved && m.outcome == Outcome.UNRESOLVED, "closed");
        require(block.timestamp < m.bettingDeadline, "trading closed");
        require(msg.value > 0, "zero");

        uint256 fee = (msg.value * feeBps) / 10000;
        uint256 net = msg.value - fee;
        accumulatedFees += fee;

        uint256 sharesOut;
        if (isYes) {
            (m.reserveYes, m.reserveNo, sharesOut) = _buyCalc(m.reserveYes, m.reserveNo, net);
            m.sharesYes += sharesOut;
            balYes[marketId][msg.sender] += sharesOut;
        } else {
            (m.reserveNo, m.reserveYes, sharesOut) = _buyCalc(m.reserveNo, m.reserveYes, net);
            m.sharesNo += sharesOut;
            balNo[marketId][msg.sender] += sharesOut;
        }
        require(sharesOut > 0 && sharesOut >= minSharesOut, "slippage");
        m.pot += net;
        emit Bought(marketId, msg.sender, isYes, msg.value, sharesOut);
    }

    /// @notice Sell shares back to the curve for ETH (before trading closes).
    function sell(uint256 marketId, bool isYes, uint256 shareAmount, uint256 minEthOut) external nonReentrant {
        Market storage m = _market(marketId);
        require(!m.resolved && m.outcome == Outcome.UNRESOLVED, "closed");
        require(block.timestamp < m.bettingDeadline, "trading closed");
        require(shareAmount > 0, "zero");

        uint256 grossOut;
        if (isYes) {
            require(balYes[marketId][msg.sender] >= shareAmount, "insufficient");
            (m.reserveYes, m.reserveNo, grossOut) = _sellCalc(m.reserveYes, m.reserveNo, shareAmount);
            balYes[marketId][msg.sender] -= shareAmount;
            m.sharesYes -= shareAmount;
        } else {
            require(balNo[marketId][msg.sender] >= shareAmount, "insufficient");
            (m.reserveNo, m.reserveYes, grossOut) = _sellCalc(m.reserveNo, m.reserveYes, shareAmount);
            balNo[marketId][msg.sender] -= shareAmount;
            m.sharesNo -= shareAmount;
        }

        require(grossOut > 0, "zero out");
        require(grossOut <= m.pot, "pot"); // solvency guard (should always hold)
        m.pot -= grossOut;

        uint256 fee = (grossOut * feeBps) / 10000;
        uint256 net = grossOut - fee;
        accumulatedFees += fee;

        require(net >= minEthOut, "slippage");
        _send(msg.sender, net);
        emit Sold(marketId, msg.sender, isYes, shareAmount, net);
    }

    // ------------------------------------------------------------- Resolution
    function resolve(uint256 marketId, int256 closePrice) external onlyResolver nonReentrant {
        Market storage m = _market(marketId);
        require(!m.resolved && m.outcome == Outcome.UNRESOLVED, "resolved");
        require(block.timestamp >= m.resolveTime, "too early");
        Outcome result = closePrice >= m.openPrice ? Outcome.YES : Outcome.NO;
        m.closePrice = closePrice;
        m.outcome = result;
        m.resolved = true;
        emit MarketResolved(marketId, result, closePrice, m.pot);
    }

    function cancelMarket(uint256 marketId) external onlyOwner {
        Market storage m = _market(marketId);
        require(!m.resolved, "resolved");
        m.outcome = Outcome.CANCELLED;
        m.resolved = true;
        emit MarketCancelled(marketId);
    }

    // ------------------------------------------------------------- Redeem
    /// @notice After resolution, redeem winning shares for a pro-rata slice of the pot.
    ///         If cancelled, the pot is split pro-rata across ALL outstanding shares.
    function redeem(uint256 marketId) external nonReentrant {
        Market storage m = _market(marketId);
        require(m.resolved, "not resolved");
        require(!claimed[marketId][msg.sender], "claimed");

        uint256 payout = _pendingRedeem(m, marketId, msg.sender);
        require(payout > 0, "nothing");
        claimed[marketId][msg.sender] = true;
        _send(msg.sender, payout);
        emit Redeemed(marketId, msg.sender, payout);
    }

    function withdrawFees() external onlyOwner nonReentrant {
        uint256 amt = accumulatedFees;
        require(amt > 0, "no fees");
        accumulatedFees = 0;
        _send(treasury, amt);
        emit FeesWithdrawn(treasury, amt);
    }

    // ------------------------------------------------------------- Curve math
    // Buy: add `net` collateral, mint complete sets, take `outShares` of the bought side.
    // Preserves product: newBought * newOther == bought * other.
    function _buyCalc(uint256 bought, uint256 other, uint256 net)
        private
        pure
        returns (uint256 newBought, uint256 newOther, uint256 outShares)
    {
        uint256 k = bought * other;
        newOther = other + net;
        // ceil-div so the pool keeps the rounding dust (favors solvency)
        newBought = _ceilDiv(k, newOther);
        outShares = (bought + net) - newBought;
    }

    // Sell: return `x` shares of the sold side, receive `ret` collateral.
    // Solve (sold + x - ret)*(other - ret) = sold*other  for the smaller root.
    function _sellCalc(uint256 sold, uint256 other, uint256 x)
        private
        pure
        returns (uint256 newSold, uint256 newOther, uint256 ret)
    {
        uint256 A = sold + x;
        uint256 sumAR = A + other;
        // D = (A+other)^2 - 4*(A*other - k) = (A+other)^2 - 4*x*other
        uint256 D = sumAR * sumAR - 4 * x * other;
        uint256 sq = _ceilSqrt(D); // ceil => ret rounded down (favors pool)
        ret = (sumAR - sq) / 2;
        newSold = A - ret; // sold + x - ret
        newOther = other - ret;
    }

    function _ceilDiv(uint256 a, uint256 b) private pure returns (uint256) {
        return (a + b - 1) / b;
    }

    // floor integer sqrt (Babylonian)
    function _sqrt(uint256 y) private pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = y / 2 + 1;
            while (x < z) { z = x; x = (y / x + x) / 2; }
        } else if (y != 0) {
            z = 1;
        }
    }

    function _ceilSqrt(uint256 y) private pure returns (uint256 z) {
        z = _sqrt(y);
        if (z * z < y) z += 1;
    }

    // ------------------------------------------------------------- Views
    function marketCount() external view returns (uint256) { return _markets.length; }

    function getMarket(uint256 id) external view returns (Market memory) {
        require(id < _markets.length, "no market");
        return _markets[id];
    }

    function getMarkets(uint256 start, uint256 limit) external view returns (Market[] memory page) {
        uint256 len = _markets.length;
        if (start >= len) return new Market[](0);
        uint256 end = start + limit;
        if (end > len) end = len;
        page = new Market[](end - start);
        for (uint256 i = start; i < end; i++) page[i - start] = _markets[i];
    }

    /// @notice Implied prices in basis points (yesBps + noBps == 10000).
    function getPrices(uint256 id) external view returns (uint256 yesBps, uint256 noBps) {
        Market storage m = _markets[id];
        uint256 tot = m.reserveYes + m.reserveNo;
        if (tot == 0) return (5000, 5000);
        yesBps = (m.reserveNo * 10000) / tot; // note: cross — scarce side is pricier
        noBps = 10000 - yesBps;
    }

    /// @notice Quote: shares received for buying `ethIn` (fee included).
    function calcBuyShares(uint256 id, bool isYes, uint256 ethIn) external view returns (uint256) {
        Market storage m = _markets[id];
        uint256 net = ethIn - (ethIn * feeBps) / 10000;
        (, , uint256 out) = isYes
            ? _buyCalc(m.reserveYes, m.reserveNo, net)
            : _buyCalc(m.reserveNo, m.reserveYes, net);
        return out;
    }

    /// @notice Quote: ETH received (net of fee) for selling `shares`.
    function calcSellReturn(uint256 id, bool isYes, uint256 shares) external view returns (uint256) {
        Market storage m = _markets[id];
        (, , uint256 gross) = isYes
            ? _sellCalc(m.reserveYes, m.reserveNo, shares)
            : _sellCalc(m.reserveNo, m.reserveYes, shares);
        if (gross > m.pot) gross = m.pot;
        return gross - (gross * feeBps) / 10000;
    }

    function getUserBet(uint256 id, address user) external view returns (uint256 yes, uint256 no, bool didClaim) {
        return (balYes[id][user], balNo[id][user], claimed[id][user]);
    }

    function pendingRedeem(uint256 id, address user) external view returns (uint256) {
        if (id >= _markets.length) return 0;
        Market storage m = _markets[id];
        if (!m.resolved || claimed[id][user]) return 0;
        return _pendingRedeem(m, id, user);
    }

    function _pendingRedeem(Market storage m, uint256 id, address user) private view returns (uint256) {
        if (m.outcome == Outcome.CANCELLED) {
            uint256 totalShares = m.sharesYes + m.sharesNo;
            if (totalShares == 0) return 0;
            uint256 mine = balYes[id][user] + balNo[id][user];
            return (mine * m.pot) / totalShares;
        }
        uint256 winTotal = m.outcome == Outcome.YES ? m.sharesYes : m.sharesNo;
        if (winTotal == 0) return 0;
        uint256 myWin = m.outcome == Outcome.YES ? balYes[id][user] : balNo[id][user];
        if (myWin == 0) return 0;
        return (myWin * m.pot) / winTotal;
    }

    // ------------------------------------------------------------- Internal
    function _market(uint256 id) private view returns (Market storage) {
        require(id < _markets.length, "no market");
        return _markets[id];
    }

    function _send(address to, uint256 amount) private {
        (bool ok, ) = payable(to).call{value: amount}("");
        require(ok, "ETH transfer failed");
    }

    receive() external payable { revert("Use buy"); }
}
