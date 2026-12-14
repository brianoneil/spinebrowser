### Link rules (roadmap item 6)

A link you open in another app lands in the Space it belongs to. Arc calls this Air Traffic Control. In Spine it's a short list of rules: "links containing meet.google.com open in Work."

- **A rule is some text and a Space.** The text is looked for, in any case, in the link's host and path. `meet.google.com` catches every Meet link; `github.com/acme` catches one organisation's. The scheme, query and anchor never count. The first rule that fits wins, in the order the list shows.
- **A matching link opens as a new tab in that Space.** The window moves there and the new tab is the one on screen, with focus, not the tab you last had open in that Space. The page you were on waits where it was. A Pair on screen goes to the Spine, as it does for any new tab.
- **No rule fits, nothing changes.** The link opens in the Space you're in, as it did before. A blank tab still waiting for an address takes it, unless the rule moves you to another Space: then the blank tab goes and the link gets a tab of its own there.
- **Only links from outside are routed.** Links you tap inside a page, addresses typed in the command bar and tabs you move by hand stay where you put them.
- **Rules go with their Space.** Delete a Space, or lose it to another device's sync, and its rules go too. Rules stay on the device that made them: sync doesn't carry them, so a Mac and an iPad can route differently.
- **Making one in Settings.** The **Links** section lists each rule as "text → 🗂️ Space". Remove a rule with the minus beside it, or touch and hold (right-click on the Mac) for **Remove**. To add one, type what the link contains, pick a Space, and press **Add**. Text a rule already uses is refused, since the first rule would always win. A pasted address loses its `https://`.
- **Making one from the page you're on.** Open the command bar on any page and pick **Always open example.com links in Work**. It names the site without its `www.` and the Space you're in, and it's offered only while no rule covers that site.
- **Where Settings shows it.** On the open display Links sits on the right page, after Appearance. Stacked, and in the Mac's settings window, it follows Appearance (on the Mac, the Browser row too). It shows on every device: rules do their work wherever Spine is the default browser.

| Section | Control | Default | What it does |
|---|---|---|---|
| Links | **Link contains** · Space menu · **Add** | No rules | Adds a rule: links from other apps whose host and path contain the text open in that Space. Empty, it says what a rule does, with an example. |
| Links | **Remove** on a rule | — | Takes the rule out. Links it caught open in the Space you're in again. |
