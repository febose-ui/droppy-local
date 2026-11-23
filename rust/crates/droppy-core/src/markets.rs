//! `MarketService` — the Stocks & Crypto droplet. Symbols, URLs,
//! parsers and the publish contract are pure; fetching stays a seam.

use serde_json::Value;

/// `MarketSymbols.stocks`/`crypto` — the fixed set, nothing user-sourced.
pub const STOCKS: [&str; 2] = ["NVDA", "GOOGL"];
pub const CRYPTO: [(&str, &str); 2] = [("bitcoin", "BTC"), ("ethereum", "ETH")];

/// `MarketSymbols.stockURL`.
pub fn stock_url(symbol: &str) -> String {
    format!("https://query1.finance.yahoo.com/v8/finance/chart/{symbol}?interval=1d&range=1d")
}

/// `MarketSymbols.cryptoURL`.
pub fn crypto_url() -> String {
    format!(
        "https://api.coingecko.com/api/v3/simple/price?ids={}&vs_currencies=usd&include_24hr_change=true",
        CRYPTO.iter().map(|(id, _)| *id).collect::<Vec<_>>().join(",")
    )
}

/// `MarketQuote`.
#[derive(Clone, Debug, PartialEq)]
pub struct MarketQuote {
    pub symbol: String,
    pub price: f64,
    pub change_percent: Option<f64>,
}

/// `MarketService.enabledKey`/`cacheSeconds`.
pub const ENABLED_KEY: &str = "settings.droplet.markets";
pub const CACHE_SECONDS: f64 = 60.0;
/// `publish`'s ordering — alphabetical by symbol.
pub fn sorted(mut quotes: Vec<MarketQuote>) -> Vec<MarketQuote> {
    quotes.sort_by(|a, b| a.symbol.cmp(&b.symbol));
    quotes
}

/// `MarketParser.stock` — Yahoo chart JSON. Missing meta/price means no
/// quote, never a guess.
pub fn parse_stock(data: &[u8]) -> Vec<MarketQuote> {
    let Ok(root) = serde_json::from_slice::<Value>(data) else {
        return vec![];
    };
    let Some(results) = root["chart"]["result"].as_array() else {
        return vec![];
    };
    results
        .iter()
        .filter_map(|result| {
            let meta = &result["meta"];
            let symbol = meta["symbol"].as_str()?;
            let price = number(&meta["regularMarketPrice"])?;
            let change = number(&meta["chartPreviousClose"])
                .filter(|p| *p > 0.0)
                .map(|previous| (price - previous) / previous * 100.0);
            Some(MarketQuote {
                symbol: symbol.to_string(),
                price,
                change_percent: change,
            })
        })
        .collect()
}

/// `MarketParser.crypto` — CoinGecko simple price, in the fixed order.
pub fn parse_crypto(data: &[u8]) -> Vec<MarketQuote> {
    let Ok(root) = serde_json::from_slice::<Value>(data) else {
        return vec![];
    };
    CRYPTO
        .iter()
        .filter_map(|(id, symbol)| {
            let values = &root[*id];
            let price = number(&values["usd"])?;
            Some(MarketQuote {
                symbol: (*symbol).to_string(),
                price,
                change_percent: number(&values["usd_24h_change"]),
            })
        })
        .collect()
}

/// `number` — finite, non-bool numbers only.
fn number(value: &Value) -> Option<f64> {
    value.as_f64().filter(|n| n.is_finite())
}
