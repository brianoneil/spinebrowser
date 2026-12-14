## Search engine

Where the command bar's searches go. Spine searched with DuckDuckGo and nothing else. Arc lets you choose, and the Arc import carries your choice over.

**§4.11 Settings, layout.** Right page: Appearance, **Search**, Extensions, About and a colophon. Stacked and on the Mac, Search follows Appearance.

**§4.11 Settings, table row.**

| Search | **Search with** DuckDuckGo · Google · Bing · Kagi · Ecosia · Perplexity · Custom | DuckDuckGo | Picks the engine for anything typed in the command bar that isn't an address. The row is a menu, since seven choices don't fit a segmented control. Custom opens a field for your own address, with a footnote: "%s stands for what you type." Until the address works, the footnote says so and Spine searches with DuckDuckGo. |

**§4.5 Command bar, search.**

- **You choose the engine.** Settings has one row for it, **Search with**. The default is DuckDuckGo, so nothing changes until you pick another.
- **Typing a search goes to that engine.** Whatever isn't an address becomes a search, and the **Search “…”** row opens the same results.
- **Custom takes an address with `%s`.** Spine puts what you typed where `%s` is. The address has to be http or https. Empty, missing `%s` or not an address: Spine searches with DuckDuckGo until it works, and the footnote under the field says so.
- **Queries are encoded as you'd expect.** A space is `%20`, `+` is `%2B` and `&` is `%26`, so "c++ & rust" reaches the engine as one question.
- **The engine never completes and never counts as Frequent.** Every search would otherwise make it your top site. This holds for whichever engine is chosen, and for a custom address it holds for that address's host. Switching engines frees the old one: a visit to duckduckgo.com counts as any site would. On Google, google.com stays out of Frequent and completion for the same reason (docs.google.com and mail.google.com are other sites, and count).
- **Local to the device.** The engine doesn't sync. Saved settings from an older build load with DuckDuckGo, and an engine a newer build adds reads as DuckDuckGo here.
- **The import knows the engines.** `SearchEngine.matching(host:)` maps a host such as `www.google.com` to Google, and returns nothing for a host it doesn't know.
