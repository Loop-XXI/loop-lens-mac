import Foundation

/// BTC/USD price rules. Pure functions: no network and no storage.
public enum PriceMath {
    /// A feed price this old is shown with its age.
    public static let staleAfterMs: Int64 = 60 * 60 * 1000

    /// A user-set price, else the last real feed price. Nil when neither exists. Never a stand-in price.
    public static func resolveUsd(override: Double?, feed: Double?) -> Double? {
        override ?? feed
    }

    /// Whole minutes since the feed price, once it is at least 60 minutes old.
    public static func feedAgeMinutes(asOfMillis: Int64, nowMillis: Int64) -> Int64? {
        if asOfMillis <= 0 { return nil }
        let age = nowMillis - asOfMillis
        if age < staleAfterMs { return nil }
        return age / 60_000
    }

    /// Price only when all three sources return an in-range quote.
    public static func median(_ quotes: [Double?]) -> Double? {
        let q = quotes.compactMap { $0 }.filter { $0 >= 1_000 && $0 <= 100_000_000 }.sorted()
        guard q.count == 3 else { return nil }
        return q[1]
    }

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any]
    }

    private static func number(_ any: Any?) -> Double? {
        if let s = any as? String { return Double(s) }
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }

    /// https://mempool.space/api/v1/prices -> {"USD": 104321, ...}
    public static func parseMempool(_ data: Data) -> Double? {
        number(object(data)?["USD"])
    }

    /// https://api.coinbase.com/v2/prices/BTC-USD/spot -> {"data": {"amount": "104321.55"}}
    public static func parseCoinbase(_ data: Data) -> Double? {
        number((object(data)?["data"] as? [String: Any])?["amount"])
    }

    /// https://api.kraken.com/0/public/Ticker?pair=XBTUSD -> {"result": {"XXBTZUSD": {"c": ["104321.5", "0.01"]}}}
    public static func parseKraken(_ data: Data) -> Double? {
        guard let result = object(data)?["result"] as? [String: Any],
              let pair = result.values.first as? [String: Any],
              let close = pair["c"] as? [Any] else { return nil }
        return number(close.first)
    }
}
