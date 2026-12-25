#!/usr/bin/env python3
"""Writes a made-up SecondBrain vault, NuzeHub folder and Wikipedia file for tests and screenshots. Nothing in it is real."""
import json, os, random, sqlite3, struct, sys, zlib, datetime as dt
root = sys.argv[1]; random.seed(7); now = dt.datetime.now(); day = lambda n: (now + dt.timedelta(days=n)).strftime("%Y-%m-%d")
iso = lambda n, h=9, m=0: (now + dt.timedelta(days=n)).replace(hour=h, minute=m, second=0, microsecond=0).astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
V = os.path.join(root, "SecondBrain"); H = os.path.join(root, "nuzehub"); n = 0
def put(p, s, b=False):
    p = os.path.join(V, p); os.makedirs(os.path.dirname(p), exist_ok=True); open(p, "wb").write(s if b else s.encode())
def note(folder, title, body, tags=(), privacy="local", **k):
    global n; n += 1
    x = "".join('%s: "%s"\n' % i for i in k.items())
    put("%s/%s.md" % (folder, title), '---\nid: 01FIX%05d\ntitle: "%s"\ntags: %s\nprivacy: %s\ncreated: %s\n%s---\n\n%s\n' % (n, title, json.dumps(list(tags)), privacy, day(-random.randint(1, 200)), x, body))
T = {
 "Glaciers": ["Thwaites glacier", "Sea level rise", "Ice core dating", "Albedo feedback", "Grounding line retreat", "Antarctic ice sheet", "Greenland melt season", "Permafrost thaw"],
 "Local models": ["Quantization basics", "Unified memory", "Prompt caching", "Speculative decoding", "Embedding models", "Context windows", "Tokenizers", "Evaluation harness"],
 "Home network": ["Thunderbolt bridge", "Switch port map", "Backup rotation", "Bonjour discovery", "Certificate pinning", "Power use at idle", "External drive layout", "SSH key plan"],
 "Reading": ["Seeing like a state", "The design of everyday things", "A pattern language", "How buildings learn", "Thinking in systems", "The old way", "Annals of the former world", "Longitude"],
 "Garden": ["Raised bed plan", "Tomato varieties", "Compost ratios", "Rain barrel", "Frost dates", "Pollinator strip", "Cold frame", "Soil test results"],
 "Markets": ["Dividend log", "Index fund notes", "Rate cycle", "Semiconductor supply", "Shipping costs", "Energy prices", "Rebalancing rule", "Currency exposure"],
 "Mapping": ["Map projections", "Natural Earth data", "Great circles", "Earthquake catalogs", "Coordinate systems", "Terminator line", "Tile pyramids", "Place names"]}
F = {"Glaciers": "30 Resources", "Local models": "10 Projects", "Home network": "20 Areas", "Reading": "30 Resources", "Garden": "20 Areas", "Markets": "20 Areas", "Mapping": "10 Projects"}
S = ["The main point is that small changes add up over a season.", "I want to check this against a second source.", "The numbers are easier to compare when they share one unit.", "This worked well last time and should be repeated.", "The first version was too complicated, so the plan is now shorter.", "A short test each week is enough to notice a problem.", "The older method is slower but simpler to repair.", "Two readings a day gave a clear trend.", "Keep the original file and write the summary beside it."]
allt = [t for l in T.values() for t in l]
for g, l in T.items():
    tag = g.lower().replace(" ", "-")
    note(F[g], g, "# %s\n\nIndex of what I know about this.\n\n%s\n" % (g, "\n".join("- [[%s]]" % t for t in l)), [tag, "index"])
    for i, t in enumerate(l):
        links = {l[(i + 1) % 8], l[random.randrange(8)], g} | ({random.choice(allt)} if random.random() < 0.4 else set())
        links.discard(t); p = random.sample(S, 4)
        note(F[g], t, "# %s\n\n%s %s\n\n## Notes\n\n%s See %s.\n\n- %s\n- Compare with last year\n\n## Next\n\n- [ ] Review %s\n- [x] Collect sources\n" % (t, p[0], p[1], p[2], " and ".join("[[%s]]" % x for x in sorted(links)), p[3], t.lower()), [tag] + (["review"] if i % 3 == 0 else []))
        for k in range(1 if i % 2 else 2):
            note("40 Archives" if k else F[g], "%s, detail %d" % (t, k + 1), "# %s, detail %d\n\n%s\n\nPart of [[%s]].%s\n" % (t, k + 1, " ".join(random.sample(S, 3)), t, " Still to write: [[%s glossary]]." % g if i % 4 == 0 else ""), [tag])
for d in range(0, 14): put("Daily/%s.md" % day(-d), "---\ntitle: \"%s\"\ntags: [\"daily\"]\nprivacy: local\n---\n\n## Focus\n\n%s\n\n## Tasks\n\n- [%s] Water the seedlings\n- [ ] Read ten pages of [[%s]]\n\n## Log\n\n- 08:10 %s\n" % (day(-d), random.choice(S), "x" if d else " ", random.choice(T["Reading"]), random.choice(S)))
for i in range(3): note("00 Inbox", "Captured idea %d" % (i + 1), random.choice(S) + " #inbox")
note("20 Areas", "Medical list", "Private words that must stay hidden.", ["health"], "secret"); note("00 Inbox", "Odd header", "x")
put("00 Inbox/Unreadable header.md", "---\ntitle: [broken\n: : :\n---\nStill a note.\n")
put("Templates/Daily.md", "---\ntitle: \"{{date:YYYY-MM-DD}}\"\ntags: [\"daily\"]\nprivacy: local\n---\n\n## Focus\n\n## Tasks\n\n## Log\n")
talk = ["Welcome back.", "Today we look at how ice moves over rock.", "The grounding line is where the glacier begins to float.", "Warm water reaches it from below.", "That thins the shelf and the ice behind it speeds up.", "Measurements come from radar and from GPS stations.", "The error bars are still wide.", "In the next part we compare two models."]
for c, vids in {"Field Notes Channel": ["How glaciers flow", "Reading an ice core"], "Bench Talks": ["Running a model in 8 GB", "What quantization loses"]}.items():
    for j, t in enumerate(vids):
        vid = "fix%s%d" % (c[0], j); u = "https://www.youtube.com/watch?v=" + vid
        n += 1; put("30 Resources/YouTube/%s/%s.md" % (c, t), '---\nid: 01FIX%05d\ntitle: "%s"\nchannel: %s\nduration: "09:40"\npublished: %s\nvideo_id: %s\nwatch_url: "%s"\ntags: ["youtube", "transcript"]\nprivacy: local\n---\n\n# %s\n\n## Transcript\n\n%s\n' % (n, t, c, day(-20 - j), vid, u, t, "\n".join("- [00:%02d:%02d](%s&t=%ds) %s ^s%04d" % (k * 40 // 60, k * 40 % 60, u, k * 40, s, k) for k, s in enumerate(talk * 2))))
px = b"".join(b"\0" + bytes(v for x in range(160) for v in (40 + x, 90 + y, 180)) for y in range(90)); ch = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
put("Attachments/chart.png", b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", 160, 90, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(px)) + ch(b"IEND", b""), True)
put(".obsidian/app.json", "{}"); put(".git/HEAD", "ref: refs/heads/main\n")
os.makedirs(H, exist_ok=True)
src = [("BBC World", "https://feeds.bbci.co.uk/news/world/rss.xml"), ("NPR", "https://feeds.npr.org/1001/rss.xml"), ("The Guardian World", "https://www.theguardian.com/world/rss"), ("Al Jazeera", "https://www.aljazeera.com/xml/rss/all.xml"), ("Ars Technica", "https://feeds.arstechnica.com/arstechnica/index"), ("NASA", "https://www.nasa.gov/feed/")]
json.dump({"desk": {"prefs": {"displayName": "Demo", "sources": [{"id": "s%d" % i, "name": a, "url": b, "enabled": True} for i, (a, b) in enumerate(src)], "topics": [{"id": "t%d" % i, "name": a, "weight": w} for i, (a, w) in enumerate([("Climate", 9), ("Artificial intelligence", 8), ("Space", 7), ("Economy", 6), ("Earthquakes", 5)])], "blockKeywords": ["celebrity"], "boostKeywords": ["glacier"], "holdingsNote": "Made-up holdings"},
 "tasks": [{"id": "k%d" % i, "title": t, "createdAt": iso(-3), "priority": p, "due": day(d)} for i, (t, p, d) in enumerate([("Send the garden plan", "high", 0), ("Label the network cables", "medium", 1), ("Order seed trays", "low", 3), ("Review the backup log", "medium", 0), ("Finish the map projection notes", "high", 2), ("Return library books", "low", 5)])],
 "events": [{"id": "e%d" % i, "title": t, "start": iso(d, h), "end": iso(d, h + 1)} for i, (t, d, h) in enumerate([("Dentist", 1, 14), ("Reading group", 2, 18), ("Call about the roof", 0, 16), ("Seed swap", 5, 10), ("Weekly review", 3, 9)])],
 "watchlist": ["AAPL", "MSFT", "NVDA", "SPY", "BTC-USD", "ETH-USD", "EURUSD=X", "GC=F"], "alerts": [{"id": "a1", "symbol": "AAPL", "price": 150, "direction": "below"}], "newsVotes": [], "savedLinks": [{"id": "l1", "url": "https://www.naturalearthdata.com/", "title": "Natural Earth"}],
 "clippings": [{"id": "c1", "url": "https://example.com/ice", "title": "A clipped story about ice shelves", "text": "Words kept from the page.", "at": iso(-4)}], "timeline": [{"id": "h1", "at": iso(-1, 7), "brief": "Yesterday's brief: two tasks were due and one event was planned.", "headlines": [{"title": "Example headline", "url": "https://example.com/1", "source": "Example"}]}],
 "mapPins": [{"id": "m1", "title": "Field station", "lat": -75.1, "lon": -106.7}, {"id": "m2", "title": "Workshop", "lat": 45.5, "lon": -73.6}], "chatLogs": [{"id": "g1", "title": "Old chat", "turns": [{"role": "user", "content": "What is on today?"}, {"role": "assistant", "content": "One call at four."}]}]},
 "brain": {"notes": [{"id": "01HUBONLY1", "title": "Only in NuzeHub", "body": "This note was never written to the vault.", "para": "inbox", "tags": ["nuzehub"]}]}, "aiKeys": {"openai": "not-a-real-key"}}, open(os.path.join(H, "instance.json"), "w"))
w = os.path.join(root, "wikipedia.sqlite"); db = sqlite3.connect(w)
A = [("Glacier", "A persistent body of dense ice that moves under its own weight."), ("Map projection", "A way to flatten a globe's surface into a plane."), ("Earthquake", "The shaking of the surface of the Earth from a sudden release of energy."), ("Tropical cyclone", "A rapidly rotating storm system with a low-pressure center."), ("Quantization (signal processing)", "Mapping input values from a large set to output values in a smaller set."), ("Thunderbolt (interface)", "A hardware interface for connecting external peripherals to a computer."), ("Compost", "A mixture of ingredients used as plant fertilizer."), ("Longitude", "A geographic coordinate that gives the east-west position of a point.")]
db.executescript("CREATE TABLE meta(key TEXT, value TEXT); CREATE TABLE articles(rowid INTEGER PRIMARY KEY, wid INTEGER, title TEXT, url TEXT, abstract TEXT, text TEXT); CREATE VIRTUAL TABLE wiki_fts USING fts5(title, abstract, text);"); db.execute("INSERT INTO meta VALUES('articles', ?)", (str(len(A)),))
for i, (t, a) in enumerate(A, 1):
    x = a + "\n\nThis is a short made-up entry written for testing. " + " ".join(S[:5]); db.execute("INSERT INTO articles VALUES(?,?,?,?,?,?)", (i, i, t, "https://en.wikipedia.org/wiki/" + t.replace(" ", "_"), a, x)); db.execute("INSERT INTO wiki_fts(rowid,title,abstract,text) VALUES(?,?,?,?)", (i, t, a, x))
db.commit(); db.close(); print("notes", sum(f.endswith(".md") for _, _, l in os.walk(V) for f in l))
