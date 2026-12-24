# Antigravity Podwise Synthesis & Bilingual Translation Specification

> **Role:** Turn a locally transcribed episode (`metadata.json` + `shownotes.md` + `transcript_raw.json`) into a publication-grade `notes.json` that renders directly into your Notion podcast database (configured in `config/notion.json`) via `src/podcast_pipeline/render_notion_md.py` and Notion MCP.

---

## 1. Required Inputs & Outputs

### Inputs (read from `episodes/<episode_id>/`)
1. `metadata.json` — canonical show/episode metadata (`podcast.title`, `episode.title`, `canonical_url`, `episode.pub_date_cst`/`pub_date_utc`, `episode.cover_url`, `language`, `speakers_from_shownotes`, `chapters_from_shownotes`, `audio.url`).
2. `shownotes.md` — full publisher show notes, guest bios, brand/term spellings, links, and original chapter markers.
3. `transcript_raw.json` — local CoreML Senko (or MLX Sortformer) + Qwen3-ASR output containing `turns[]` (`index`, `start`, `end`, `time`, `speaker`, `text`, `language`), `duration_seconds`, and `speaker_stats`.

### Output
- `episodes/<episode_id>/notes.json` — UTF-8 JSON conforming strictly to **Section 5** below.
- Next step after writing `notes.json`: run `render_notion_md.py` to produce `final_podwise.md`, `notion_payload.json`, and `notion_chunks/chunk_*.md`, then sync to Notion via Notion MCP (`notion-create-pages` + `notion-update-page`).

---

## 2. Mode Detection (`single_lang` vs. `en_bilingual`)

Determine `"is_bilingual"` before drafting:

| Source Episode Language | `"is_bilingual"` | JSON Output Format |
|---|---|---|
| **Mandarin / Chinese** (`zh-CN` / `zh-TW`), including normal ZH-EN code-switching (occasional English brands/acronyms like `ZARA`, `Shein`, `DTC`, `CapEx`, `AI`) | `false` | **Single-language Chinese.** Write all 6 AI sections and proofread transcript in crisp Simplified Chinese while keeping natural English terms/brands verbatim. Omit `translation` / `*_zh` fields (or leave `null`). |
| **English** (`en*`) or **true bilingual / English-guest episode** (substantial English speech) | `true` | **Full EN + ZH Bilingual.** Produce original English AND paired Simplified Chinese (`translation`, `question_zh`, `answer_zh`, `term_zh`, `description_zh`, `title_zh`, `summary_zh`) across **all** sections (Summary, Takeaways, Q&A, Keywords, Highlights, Mindmap, and every Transcript chapter/turn). `render_notion_md.py` automatically styles every Chinese block in Podwise's signature `purple_bg`. |

*(If the user explicitly requests bilingual output for a Chinese episode, set `"is_bilingual": true` and follow the paired schema.)*

---

## 3. Synthesis & Quality Bar (Step-by-Step)

### Step 1: Speaker Name Resolution
- Never leave generic `Speaker 1` / `Speaker 2` labels when real names can be deduced.
- Cross-reference `metadata.speakers_from_shownotes`, `shownotes.md`, `podcast.podcasters`, and the first 3–5 minutes of `transcript_raw.json` (self-introductions, host welcoming guest, interviewer question cadence vs. guest monologue share).
- Map every diarization ID consistently across the entire episode (e.g., `Speaker 1` → `麻花`, `Speaker 2` → `吕昌福`).
- If an uncredited speaker appears, use clean role labels (`Host` / `Guest` or `主持人` / `嘉宾`).
- Save the resolved mapping under `"speaker_map"` in `notes.json` for auditability.

### Step 2: ASR Proofreading & Proper-Noun Repair (Zero Fabrication)
- Correct homophone errors, garbled brand/person/company names, tickers, and domain jargon using `shownotes.md`, `metadata.json`, and conversation context (e.g., `西音` → `Shein`, `扎拉` → `ZARA`, `迪踢西` → `DTC`, `梅西百货` / `Macy's`).
- Fix punctuation and sentence boundaries cleanly; remove extreme ASR glitches/repetitions only.
- **Strictly faithful:** Preserve the speakers' original arguments, numbers, caveats, and voice. Never invent facts, compress full dialogue into summaries inside `turns[]`, or silently drop segments.
- **Coverage check:** Verify proofread `turns[]` span from the start of speech (`~00:00:00`) through the end of the episode (`~duration_seconds`) with no missing middle or tail sections.
- Merge fragmented consecutive turns by the same speaker when ASR split mid-thought into readable paragraph-length turns (~1–5 sentences), preserving the turn's earliest `start` timestamp (`HH:MM:SS`).

### Step 3: Chapter Segmentation & Alignment (`chapters[]`)
- **If `chapters_from_shownotes` exists:** Use it as the primary structural anchor.
  - If there are 6–15 shownote chapters, align directly to them.
  - If there are 16–25+ very granular shownote timestamps (common on Xiaoyuzhou), either keep them if each has rich dialogue OR group tightly related adjacent markers into **8–15 cohesive chapters** so every chapter has a meaningful summary and clean reading rhythm.
  - Always include an opening intro chapter starting at `"00:00:00"` (`start: 0`) if the first shownote timestamp begins later (e.g., `02:53`).
- **If no shownote chapters exist:** Segment the transcript chronologically into **6–12 logical chapters** at natural topic shifts.
- For each chapter:
  - `title`: crisp, informative title (do **not** prefix with timestamp — `render_notion_md.py` renders `(HH:MM:SS)` inside the chapter summary callout).
  - `time`: canonical `HH:MM:SS` string (e.g., `"00:02:53"`), plus integer/float `start` in seconds.
  - `summary`: 2–4 concrete sentences capturing the specific claims, mechanisms, cases, and numbers discussed in that chapter (never generic filler like *"这一章讨论了定价问题"*). If a chapter is a sponsor/ad read, note `[AD]` in the title.
  - `turns`: every proofread speaker turn belonging to `[chapter.start, next_chapter.start)` in strict chronological order.

### Step 4: Six Structured Podwise Sections
1. **`summary` (Overview — 1 to 3 paragraphs):**
   - Synthesize the episode's central thesis, the guest's core analytical framework, concrete numbers/metrics, named tradeoffs, and ultimate conclusion in crisp, direct prose.
   - **Never** open with press-release or meta-summary filler (*"This episode explores..."*, *"The conversation covers..."*, *"Key themes include..."*, *"在本期节目中，主播采访了……"*, *"本期节目探讨了……"*); state the actual arguments, mechanisms, and conclusions directly.
2. **`takeaways` (8–12 Sharp Insights):**
   - Each bullet must be a self-contained, high-signal claim with concrete logic, numbers, or counter-intuitive mechanisms (1–2 sentences each) — reject vague topic labels.
   - Cover the full breadth of the episode (beginning, middle, AND closing third), never stopping at the opening 15 minutes.
3. **`qas` (10–18 Sharp Q&As):**
   - Distill 10–18 substantive questions actually raised or answered in the episode.
   - Frame `question` sharply (as an informed listener or researcher would ask it) and write `answer` thoroughly (2–5 sentences) grounded strictly in the guest/host's actual statements, numbers, and examples.
   - Do not prefix `question` with `Q:` or `answer` with `A:` — `render_notion_md.py` adds `Q:` and `> A:` automatically.
4. **`keywords` (10–25 Contextual Keywords / Glossary):**
   - Extract the key domain concepts, business models, companies, people, frameworks, and acronyms discussed in the episode.
   - Each `description` (1–2 concise sentences) must define the term **and** tie it to its role in this specific episode.
   - In bilingual mode, finalize `keywords` **first** so every term (`term` → `term_zh`) is translated identically across Summary, Takeaways, Q&A, Mindmap, and Transcript.
5. **`highlights` (8–15 Verbatim Quotes with Timestamps):**
   - Select 8–15 genuinely quotable, memorable, or punchy statements **verbatim** from the proofread transcript (fix obvious ASR typos only; do not rewrite into generic prose).
   - Every item MUST include the exact `HH:MM:SS` timestamp of the turn where it was spoken.
6. **`mindmap` (Strict 2-Level Hierarchy Matching Transcript Chapters):**
   - Structure strictly as **Parts → Chapters → flat `bullets[]`** (Notion toggle limit = 2 nested toggle levels):
     - Group the episode into **2–5 logical Parts** (e.g., `Part 1: ...` / `第一部分：...`).
     - Under each Part, list its **Chapters** (aligning cleanly with `chapters[].title`).
     - Under each Chapter, provide **2–5 crisp bullet points** summarizing concrete arguments, data points, or cases.

---

## 4. EN→ZH Bilingual Translation Rules (`is_bilingual: true`)

Apply these rules whenever translating English content into Simplified Chinese:

1. **Glossary-First Consistency:** Establish `keywords[]` (`term` + `term_zh`) before translating the body so company names, technical jargon, and domain frameworks stay 100% consistent across all 9 Notion sections.
2. **Natural, Domain-Accurate Chinese:** Translate into fluent, idiomatic Chinese appropriate for tech/finance/business discourse — avoid stiff word-for-word translationese.
3. **Preserve Standard Acronyms & Brands:** Keep universally used terms intact (`AI`, `LLM`, `GPU`, `CapEx`, `SaaS`, `DTC`, `IPO`, `Fed`, `NVIDIA`, `ZARA`, `Shein`), adding Chinese glosses in `keywords` where helpful.
4. **Faithful Numbers & Attribution:** Never round away, drop, or alter dates, percentages, dollar figures, or speaker attributions.
5. **Turn-Level 1:1 Alignment:** Translate `chapters[].turns[]` in cohesive chapter-sized batches for contextual continuity while keeping a clean 1:1 pairing between every English `turn.text` and `turn.translation`.
6. **Raw Clean Text in JSON (No Manual Notion Escaping):** Write normal unescaped text in `notes.json` (e.g., `$500B`, `<10%`). `render_notion_md.py` deterministically escapes `$` → `\$` (KaTeX safety) and `<` → `\<` (Notion XML safety) and formats all `<p color="purple_bg">`, `<callout>`, `<table>`, and `<toggle>` blocks.

---

## 5. Canonical `notes.json` Schema (Exact Contract for `render_notion_md.py`)

```json
{
  "schema_version": "1.0",
  "episode_id": "example000000000000000001",
  "is_bilingual": false,
  "speaker_map": {
    "Speaker 1": "麻花",
    "Speaker 2": "吕昌福"
  },
  "summary": {
    "text": "1–3 concise, substantive paragraphs synthesizing the episode...",
    "translation": null
  },
  "takeaways": [
    {
      "text": "Concrete insight 1 with specific mechanism or data...",
      "translation": null
    }
  ],
  "qas": [
    {
      "question": "Substantive question explored in the episode?",
      "question_zh": null,
      "answer": "Grounded 2–5 sentence answer based strictly on the transcript.",
      "answer_zh": null
    }
  ],
  "keywords": [
    {
      "term": "DTC",
      "description": "Direct-to-Consumer，品牌绕过经销商直接面向消费者销售的直营模式；本期重点讨论了安踏与耐克的 DTC 改造差异。",
      "term_zh": null,
      "description_zh": null
    }
  ],
  "highlights": [
    {
      "time": "00:07:43",
      "text": "20%的库存，就能让经销商一年白干。",
      "translation": null
    }
  ],
  "mindmap": [
    {
      "title": "第一部分：服装定价与经销困局",
      "title_zh": null,
      "chapters": [
        {
          "title": "服装倍率，4-5倍起价",
          "title_zh": null,
          "bullets": [
            {
              "text": "传统商场品牌加价倍率通常 4–5 倍起步",
              "translation": null
            }
          ]
        }
      ]
    }
  ],
  "chapters": [
    {
      "title": "服装倍率，4-5倍起价",
      "title_zh": null,
      "time": "00:02:53",
      "start": 173,
      "summary": "2–4 sentence chapter summary with concrete facts and logic...",
      "summary_zh": null,
      "turns": [
        {
          "speaker": "麻花",
          "time": "00:02:53",
          "start": 173,
          "text": "Proofread verbatim speaker turn text...",
          "translation": null
        }
      ]
    }
  ]
}
```

> **Bilingual mode (`"is_bilingual": true`):** Populate every `translation`, `question_zh`, `answer_zh`, `term_zh`, `description_zh`, `title_zh`, and `summary_zh` string with Simplified Chinese. Never leave empty strings `""` where a translation is expected.

---

## 6. Post-Synthesis Self-Check & Notion Sync Checklist

Before declaring an episode complete:
1. **Valid JSON & Schema:** `notes.json` parses cleanly; all 7 keys (`summary`, `takeaways`, `qas`, `keywords`, `highlights`, `mindmap`, `chapters`) are non-empty.
2. **Count & Quality Targets:**
   - `takeaways`: 8–12 sharp items
   - `qas`: 10–18 substantive pairs (no `Q:`/`A:` prefixes)
   - `keywords`: 10–25 terms with episode-specific descriptions
   - `highlights`: 8–15 verbatim quotes with valid `HH:MM:SS` timestamps
   - `mindmap`: 2–5 Parts, strictly 2 toggle levels (`Part` → `Chapter` → flat bullets), aligned with `chapters`
   - `chapters`: full episode coverage from `00:00:00` to end, all speakers resolved to real names, zero dropped transcript segments
3. **Render & Inspect:** Run `render_notion_md.py` on the episode directory and verify:
   - `final_podwise.md` has all 9 Podwise sections (`audio`/`embed`, TOC, Summary, Takeaways, Q&A, Keywords, Highlights, Mindmap, Transcript).
   - `notion_payload.json` contains exact `Podwise Database` `data_source_id`, `icon`, `mcp_safe_properties` (`Episode`, `Podcast`, `Link` — strictly keys without `:` or spaces), and full `properties` (for REST API use).
   - Every file in `notion_chunks/` is `<= 9,000` chars (`DEFAULT_MAX_CHUNK_CHARS = 9000`, including any `chunk_02_main_cont.md` continuation chunks) with balanced XML tags and no split bilingual turns.
4. **Sync via Notion MCP:**
   - Check for duplicate page by canonical `Link` first (search `Podwise Database`).
   - Create page via `notion-create-pages` using `mcp_safe_properties` from `notion_payload.json` (avoiding `:`/space key coercion in `call_mcp_tool`, matching existing `Podwise Database` rows), `icon`, and `chunk_01_main.md`.
   - Append remaining chunks (`chunk_02_main_cont.md`, `chunk_XX_transcript.md`, ...) sequentially via `notion-update-page` (`insert_content` at end).
