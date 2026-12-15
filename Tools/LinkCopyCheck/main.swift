import Foundation

var failures = 0

func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { print("ok   \(label)") } else { failures += 1; print("FAIL \(label) \(detail())") }
}

/// Cleans an address and compares the text that comes back.
func clean(_ label: String, _ address: String, _ want: String) {
    guard let url = URL(string: address) else { return check(label, false, "not an address: \(address)") }
    let got = LinkCopy.clean(url).absoluteString
    check(label, got == want, "got \(got) want \(want)")
}

func markdown(_ label: String, _ title: String, _ address: String, _ want: String) {
    guard let url = URL(string: address) else { return check(label, false, "not an address: \(address)") }
    let got = LinkCopy.markdown(title: title, url: url)
    check(label, got == want, "got \(got) want \(want)")
}

// MARK: Tracking parameters

clean("1 nothing to remove", "https://example.com/a/b?id=7&q=tea", "https://example.com/a/b?id=7&q=tea")
clean("2 no query", "https://example.com/a/b", "https://example.com/a/b")
clean("3 utm family goes",
      "https://example.com/post?utm_source=news&utm_medium=email&utm_campaign=spring&utm_term=x&utm_content=y&utm_id=3",
      "https://example.com/post")
clean("4 the rest keeps its order",
      "https://example.com/post?a=1&utm_source=news&b=2&fbclid=IwAR0&c=3",
      "https://example.com/post?a=1&b=2&c=3")
clean("5 fragment stays", "https://example.com/post?utm_source=news#section-2", "https://example.com/post#section-2")
clean("6 fragment stays beside kept parameters",
      "https://example.com/post?id=7&gclid=abc#top", "https://example.com/post?id=7#top")
clean("7 a tracker's name inside a fragment is left alone",
      "https://example.com/app#/view?utm_source=x", "https://example.com/app#/view?utm_source=x")
for name in ["fbclid", "gclid", "dclid", "msclkid", "mc_eid", "igshid", "_hsenc", "_hsmi", "mkt_tok",
             "gbraid", "wbraid", "yclid", "twclid", "ttclid", "mc_cid", "srsltid", "_ga", "_gl"] {
    clean("8 \(name) goes", "https://example.com/?\(name)=abc123&page=2", "https://example.com/?page=2")
}
clean("9 names match in any case", "https://example.com/?UTM_Source=a&FBCLID=b&x=1", "https://example.com/?x=1")
clean("10 an encoded name still matches", "https://example.com/?utm%5Fsource=a&x=1", "https://example.com/?x=1")
clean("11 a name that only contains a tracker stays",
      "https://example.com/?my_utm_source=a&gclid2=b&xfbclid=c", "https://example.com/?my_utm_source=a&gclid2=b&xfbclid=c")
clean("12 a bare utm stays", "https://example.com/?utm=1", "https://example.com/?utm=1")
clean("13 values keep their encoding",
      "https://example.com/s?q=c%2B%2B+%26+rust&utm_source=x&next=%2Fhome%3Fa%3D1",
      "https://example.com/s?q=c%2B%2B+%26+rust&next=%2Fhome%3Fa%3D1")
clean("14 a tracker with no value goes", "https://example.com/?fbclid&x=1", "https://example.com/?x=1")
clean("15 a parameter with no value stays", "https://example.com/?print&utm_source=x", "https://example.com/?print")
clean("16 repeated parameters stay", "https://example.com/?tag=a&tag=b&utm_source=x", "https://example.com/?tag=a&tag=b")
clean("17 a tracker named in a value stays",
      "https://example.com/?next=utm_source&ref=gclid", "https://example.com/?next=utm_source&ref=gclid")
clean("18 an empty piece left behind goes with the query", "https://example.com/?utm_source=x&", "https://example.com/")
clean("19 port, user and path survive",
      "https://user@example.com:8443/a%20b/c;v=1?utm_source=x&k=v", "https://user@example.com:8443/a%20b/c;v=1?k=v")
clean("20 http is cleaned too", "http://example.com/?utm_source=x&k=v", "http://example.com/?k=v")
clean("21 other schemes are left alone", "file:///tmp/a.html?utm_source=x", "file:///tmp/a.html?utm_source=x")
clean("22 mailto is left alone", "mailto:a@example.com?utm_source=x", "mailto:a@example.com?utm_source=x")
clean("23 matomo and hubspot ads families go",
      "https://example.com/?mtm_campaign=a&hsa_cam=b&hsa_grp=c&k=v", "https://example.com/?k=v")
clean("24 common names that aren't trackers stay",
      "https://example.com/?ref=home&source=feed&id=1&si=abc&pk_id=9", "https://example.com/?ref=home&source=feed&id=1&si=abc&pk_id=9")
clean("25 a second ? belongs to the value",
      "https://example.com/?next=/a?b=1&utm_source=x", "https://example.com/?next=/a?b=1")

// Cleaning twice changes nothing more.
do {
    let once = LinkCopy.clean(URL(string: "https://example.com/p?a=1&utm_source=x&fbclid=y#f")!)
    check("26 clean is stable", LinkCopy.clean(once) == once, "\(LinkCopy.clean(once))")
}

// MARK: Markdown

markdown("30 plain", "Spine", "https://example.com/", "[Spine](https://example.com/)")
markdown("31 square brackets in the title", "[Draft] Notes [v2]", "https://example.com/n",
         "[\\[Draft\\] Notes \\[v2\\]](https://example.com/n)")
markdown("32 round brackets in the address", "Spine (book)", "https://en.wikipedia.org/wiki/Spine_(book)",
         "[Spine (book)](https://en.wikipedia.org/wiki/Spine_%28book%29)")
markdown("33 an unbalanced bracket in the address", "Odd", "https://example.com/a)b?x=(1",
         "[Odd](https://example.com/a%29b?x=%281)")
markdown("34 a backslash in the title", "C:\\temp]", "https://example.com/", "[C:\\\\temp\\]](https://example.com/)")
markdown("35 line breaks in the title", "One\nTwo\t Three ", "https://example.com/", "[One Two Three](https://example.com/)")
markdown("36 an empty title takes the site's name", "", "https://www.example.com/a", "[example.com](https://www.example.com/a)")
markdown("37 a blank title takes the site's name", "  \n ", "https://example.com/a", "[example.com](https://example.com/a)")
markdown("38 other marks in the title are left alone", "a_b *c* `d` (e) <f>", "https://example.com/",
         "[a_b *c* `d` (e) <f>](https://example.com/)")
markdown("39 fragment and query stay", "T", "https://example.com/p?id=7#s(1)", "[T](https://example.com/p?id=7#s%281%29)")

// The link's text ends at the first unescaped ], and the address at the first ).
do {
    let text = LinkCopy.markdown(title: "a]b[c\\", url: URL(string: "https://example.com/x_(y)_(z)")!)
    var unescapedClose = 0
    var index = text.startIndex
    while index < text.endIndex {
        if text[index] == "\\" { index = text.index(index, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex; continue }
        if text[index] == "]" { unescapedClose += 1 }
        index = text.index(after: index)
    }
    check("40 one closing bracket ends the text", unescapedClose == 1, text)
    check("41 one closing round bracket ends the address", text.filter { $0 == ")" }.count == 1 && text.hasSuffix(")"), text)
}

print(failures == 0 ? "All checks passed." : "\(failures) checks failed.")
exit(failures == 0 ? 0 : 1)
