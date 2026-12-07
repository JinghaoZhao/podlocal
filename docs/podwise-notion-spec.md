# Podwise-Style Notion Format Specification

> **Config template:** [`config/notion.example.json`](../config/notion.example.json) (copy to `config/notion.json` locally)  
> **Renderer:** [`src/podcast_pipeline/render_notion_md.py`](../src/podcast_pipeline/render_notion_md.py)

---

## 1. Target Notion Database Schema

| Field | Value |
|---|---|
| **Database Name** | `Podwise Database` *(or any custom podcast database configured in `config/notion.json`)* |
| **Database ID** | `YOUR_NOTION_DATABASE_ID` |
| **Data Source ID** | `YOUR_NOTION_DATA_SOURCE_ID` |
| **Data Source URL** | `collection://YOUR_NOTION_DATA_SOURCE_ID` |
| **Page Icon** | External URL of episode cover art (`metadata.episode.cover_url`, fallback `metadata.podcast.cover_url`) |

### Exact Properties (5 Columns)

| Notion Property | Type | MCP `notion-create-pages` Key(s) | Value Source |
|---|---|---|---|
| `Episode` | `title` | `"Episode"` | `metadata.episode.title` |
| `Podcast` | `text` | `"Podcast"` | `metadata.podcast.title` |
| `Link` | `url` | `"Link"` | `metadata.canonical_url` (with `?s=` tracking params stripped) |
| `Publish Time` | `date` | `"date:Publish Time:start"`, `"date:Publish Time:is_datetime"` | ISO string (`YYYY-MM-DD` with `is_datetime: 0`, or ISO datetime with `is_datetime: 1`) |
| `Created time` | `created_time` | *(read-only — never send)* | Auto-populated by Notion |

Example `properties` payload (full REST / standard schema):
```json
{
  "Episode": "E01｜零售定价与供应链拆解示例",
  "Podcast": "商业观察101",
  "Link": "https://www.xiaoyuzhoufm.com/episode/example000000000000000001",
  "date:Publish Time:start": "2026-01-15T08:00:00+08:00",
  "date:Publish Time:is_datetime": 1
}
```

Example `mcp_safe_properties` payload (recommended for MCP clients whose tool serializer dislikes `:` or spaces in nested object keys):
```json
{
  "Episode": "E01｜零售定价与供应链拆解示例",
  "Podcast": "商业观察101",
  "Link": "https://www.xiaoyuzhoufm.com/episode/example000000000000000001"
}
```

---

## 2. Mode Detection (`single_lang` vs. `en_bilingual`)

`render_notion_md.py` selects between two exact rendering modes:
- **`single_lang` (`zh` mode):** Used when source episode is Chinese-only (e.g., Xiaoyuzhou Mandarin podcasts without English→Chinese translation).
- **`bilingual` (`en_bilingual` mode):** Used when `notes.is_bilingual == true`, OR `metadata.language.is_bilingual == true`, OR any section/turn in `notes.json` carries non-empty translation fields (`translation`, `zh`, `*_zh`, `*_translation`, `mindmap_zh`).
  - All Chinese translations use Notion's signature `color="purple_bg"` styling directly beneath the English original.

---

## 3. Exact 9-Section Page Body Layout (Notion-Flavored Markdown)

### Section 1: Media Embed
- Audio podcast (Xiaoyuzhou, Apple Podcasts, RSS, direct audio):
  ```markdown
  <audio source="https://media.xyzcdn.net/..." />
  ```
- YouTube video episode:
  ```markdown
  <embed source="https://www.youtube.com/watch?v=..." />
  ```
*(Omitted cleanly only if neither audio URL nor YouTube URL exists, e.g., local-only offline file.)*

### Section 2: Table of Contents
```markdown
<table-of-contents color="gray" />
```

### Section 3: `## Summary`
- **Single-language (`zh`):**
  ```markdown
  ## Summary

  这是一段完整、连贯的节目核心内容概述……
  ```
- **Bilingual (`en_bilingual`):**
  ```markdown
  ## Summary

  English summary paragraph...

  <p color="purple_bg">
  中文翻译段落……
  </p>
  ```
  *(If there are multiple summary paragraphs, each English paragraph is paired with its corresponding `<p color="purple_bg">` block directly below it.)*

### Section 4: `## Takeaways`
- **Single-language (`zh`):** Standard Markdown bullet list (8–12 crisp insights):
  ```markdown
  ## Takeaways

  - 第一条核心洞察……
  - 第二条核心洞察……
  ```
- **Bilingual (`en_bilingual`):** Explicit `<ul>` / `<li>` list pairing each English item with a `purple_bg` Chinese `<li>`:
  ```markdown
  ## Takeaways

  <ul>
  <li>
  English takeaway 1...
  </li>
  <li color="purple_bg">
  中文要点 1……
  </li>
  <li>
  English takeaway 2...
  </li>
  <li color="purple_bg">
  中文要点 2……
  </li>
  </ul>
  ```

### Section 5: `## Q&A`
- **Single-language (`zh`):**
  ```markdown
  ## Q&A

  Q: 问题一？

  > A: 回答一。

  Q: 问题二？

  > A: 回答二。
  ```
- **Bilingual (`en_bilingual`):**
  ```markdown
  ## Q&A

  Q: English question 1?

  <p color="purple_bg">
  Q: 中文问题一？
  </p>

  > A: English answer 1.

  <quote color="purple_bg">
  A: 中文回答一。
  </quote>
  ```

### Section 6: `## Keywords`
Uses `<table header-column="true">` (first column shaded as term header).
- **Single-language (`zh`):**
  ```markdown
  ## Keywords

  <table header-column="true">
  <tr><td>服装倍率</td><td>吊牌价与出厂成本价的比值，传统线下品牌通常在 4–5 倍起。</td></tr>
  <tr><td>DTC</td><td>Direct-to-Consumer，品牌跳过经销商直接面向消费者销售的直营模式。</td></tr>
  </table>
  ```
- **Bilingual (`en_bilingual`):** Each English `<tr>` is immediately followed by a Chinese translation `<tr>` whose cell contents are wrapped in `<span color="purple_bg">...</span>`:
  ```markdown
  ## Keywords

  <table header-column="true">
  <tr><td>DTC</td><td>Direct-to-Consumer retail model bypassing wholesale distributors.</td></tr>
  <tr><td><span color="purple_bg">直面消费者（DTC）</span></td><td><span color="purple_bg">品牌跳过批发经销商直接面向消费者销售的零售模式。</span></td></tr>
  </table>
  ```

### Section 7: `## Highlights`
Each verbatim quote lives inside a `💡` callout with `gray_bg` and a gray `(HH:MM:SS)` timestamp prefix.
- **Single-language (`zh`):**
  ```markdown
  ## Highlights

  <callout icon="💡" color="gray_bg">
  <span color="gray">(00:07:43)<br /></span>20%的库存，就能让经销商一年白干。
  </callout>
  ```
- **Bilingual (`en_bilingual`):** Chinese translation is appended inside the **same** callout after `<br />`:
  ```markdown
  ## Highlights

  <callout icon="💡" color="gray_bg">
  <span color="gray">(00:07:43)<br /></span>Just 20% unsold inventory can wipe out a distributor's entire year of profit.<br /><span color="purple_bg">仅仅20%的滞销库存，就足以让经销商一年白干。</span>
  </callout>
  ```

### Section 8: `## Mindmap`
Nested **2-level** `<toggle>` blocks (Parts → Chapters → bullet points), respecting Notion's 2-level nesting rule cleanly.
- **Single-language (`zh`):**
  ```markdown
  ## Mindmap

  <toggle>
  Part 1: 服装定价与经销困局

  <toggle>
  服装倍率与定价逻辑

  - 传统商场品牌倍率通常 4–5 倍起
  - 扣点、租金与库存折旧占去大头
  </toggle>
  </toggle>
  ```
- **Bilingual (`en_bilingual`):** All English `<toggle>` parts first, then a horizontal divider `---`, then all Chinese `<toggle color="purple_bg">` parts:
  ```markdown
  ## Mindmap

  <toggle>
  Part 1: Pricing & Distribution Dilemma

  <toggle>
  Markup Multiples

  - Mall brands typically price at 4–5x cost
  </toggle>
  </toggle>

  ---

  <toggle color="purple_bg">
  第一部分：定价与经销困局

  <toggle color="purple_bg">
  服装倍率与定价逻辑

  - 传统商场品牌倍率通常 4–5 倍起
  </toggle>
  </toggle>
  ```

### Section 9: `## Transcript` (Chapter-Grouped Podwise v2.0 Style)
Chapters are separated by `---`. Each chapter contains:
1. Chapter heading (`### ...`; bilingual appends `<h3 color="purple_bg">\n...\n</h3>`)
2. Chapter summary callout (`<callout icon="📝">...`) with `(HH:MM:SS)` gray timestamp (bilingual appends `<br /><span color="purple_bg">...</span>`)
3. Speaker turns with bold+underlined speaker header (`<b><u>Speaker Name:<br /></u></b>Turn text...`; bilingual adds `\n\n<p color="purple_bg">\n中文翻译\n</p>`).

- **Single-language (`zh`):**
  ```markdown
  ## Transcript

  ### 服装倍率，4-5倍起价

  <callout icon="📝">
  <span color="gray">(00:02:53)<br /></span>拆解传统线下服装品牌 4–5 倍起价的成本结构与商场扣点逻辑。
  </callout>

  <b><u>麻花:<br /></u></b>大家逛商场的时候可能会发现，现在一件普通外套动辄两三千块……

  <b><u>吕昌福:<br /></u></b>其实传统线下服装品牌的加价倍率，4到5倍只是起步价……

  ---

  ### 20%的库存，就能让经销商一年白干
  ...
  ```
- **Bilingual (`en_bilingual`):**
  ```markdown
  ## Transcript

  ### Pricing Multiples Start at 4-5x

  <h3 color="purple_bg">
  服装倍率，4-5倍起价
  </h3>

  <callout icon="📝">
  <span color="gray">(00:02:53)<br /></span>Breaks down why offline apparel brands price at 4–5x manufacturing cost.<br /><span color="purple_bg">拆解线下服装品牌为何按出厂成本 4–5 倍起价。</span>
  </callout>

  <b><u>Host:<br /></u></b>When you walk into a mall today, a basic jacket easily costs \$300 to \$500...

  <p color="purple_bg">
  当你今天走进商场，一件基础款外套动辄就要300到500美元……
  </p>
  ```

---

## 4. Notion-Flavored Markdown Escaping & Formatting Rules

1. **Escape literal `$` as `\$`:**
   - Notion parses `$...$` as inline KaTeX math and `$$` as display math.
   - Any literal currency or variable symbol (e.g., `$100`, `$500B`, `$NVDA`) MUST be escaped to `\$100`, `\$500B`, `\$NVDA` (avoiding double-escaping if already `\$`).
2. **Escape literal `<` as `\<`:**
   - Notion parses `<...>` as custom Notion XML tags (`<callout>`, `<toggle>`, `<span color="...">`, `<mention>`, etc.).
   - Any literal `<` in user text (e.g., `<10%`, `price < 50`, `<script>`, `x<y`) MUST be escaped to `\<10%`, `price \< 50`, `\<script>`, `x\<y` so the parser never misinterprets it as an unclosed or invalid XML tag.
3. **Never place blank lines touching opening/closing XML tags:**
   - Good:
     ```markdown
     <p color="purple_bg">
     中文翻译
     </p>
     ```
   - Bad (breaks Notion parser / creates empty blocks):
     ```markdown
     <p color="purple_bg">

     中文翻译

     </p>
     ```
   - Inside single-block XML wrappers (`<p>`, `<li>`, `<quote>`, `<h3>`, `<callout>`, `<td>`), internal line breaks are normalized to `<br />` rather than blank lines.
   - Inside `<toggle>`, the title starts immediately on the line after `<toggle>` (no blank line before title) and `</toggle>` immediately follows the last content line (no blank line before `</toggle>`).
4. **Canonical Timestamps `(HH:MM:SS)`:**
   - Normalize `"02:53"`, `173`, `173.4`, or `"0:02:53"` uniformly to `(00:02:53)`.
5. **Chunking for Notion MCP Uploads (`≤ 9,000 chars` per chunk by default):**
   - `chunk_01_main.md`: Media embed + TOC + leading main sections (`## Summary`, `## Takeaways`, ...), split cleanly on `## ` section boundaries into `chunk_02_main_cont.md`, ... whenever main sections exceed `9,000` chars (and safely inside oversized tables/lists/toggles without ever splitting open XML tags).
   - `chunk_NN_transcript.md`: Transcript content, split cleanly on chapter `---` dividers first, and if any single chapter exceeds `9,000` chars, split cleanly on speaker turn boundaries (never splitting a bilingual turn from its `<p color="purple_bg">` translation!).
   - Upload sequence via Notion MCP:
     1. Call `notion-create-pages` with `parent: {"type": "data_source_id", "data_source_id": "<YOUR_NOTION_DATA_SOURCE_ID>"}`, `properties` = `mcp_safe_properties` from `notion_payload.json`, `icon` (external URL), and `content` = `chunk_01_main.md`.
     2. For each subsequent chunk (`chunk_02_*.md`, ...), call `notion-update-page` with `command: "insert_content"` (appending at end) and `content` = chunk text.

---

## 5. Canonical `notes.json` Input Schema

`render_notion_md.py` consumes `metadata.json` + `notes.json` (and accepts common field aliases for robustness):

```json
{
  "is_bilingual": false,
  "summary": {
    "text": "Overview paragraph(s)...",
    "translation": "(optional ZH translation when bilingual)"
  },
  "takeaways": [
    {
      "text": "Insight 1...",
      "translation": "(optional ZH translation)"
    }
  ],
  "qas": [
    {
      "question": "Question text?",
      "question_zh": "(optional)",
      "answer": "Answer text.",
      "answer_zh": "(optional)"
    }
  ],
  "keywords": [
    {
      "term": "DTC",
      "description": "Direct-to-Consumer...",
      "term_zh": "(optional)",
      "description_zh": "(optional)"
    }
  ],
  "highlights": [
    {
      "time": "00:07:43",
      "text": "Verbatim quote...",
      "translation": "(optional)"
    }
  ],
  "mindmap": [
    {
      "title": "Part 1: ...",
      "title_zh": "(optional)",
      "chapters": [
        {
          "title": "Chapter 1",
          "title_zh": "(optional)",
          "bullets": [
            { "text": "Point 1", "translation": "(optional)" }
          ]
        }
      ]
    }
  ],
  "chapters": [
    {
      "title": "Chapter 1 Title",
      "title_zh": "(optional)",
      "time": "00:02:53",
      "start": 173,
      "summary": "Chapter summary...",
      "summary_zh": "(optional)",
      "turns": [
        {
          "speaker": "麻花",
          "time": "00:02:53",
          "start": 173,
          "text": "Turn utterance text...",
          "translation": "(optional)"
        }
      ]
    }
  ]
}
```

> **Note:** `render_notion_md.py` also accepts shorthand forms: plain strings in `summary`/`takeaways`/`bullets`, aliases (`qa`, `key`/`desc`, `content`/`quote`, `*_translation`, `zh`), and a separate top-level `transcript` / `transcripts` list (auto-grouped into `chapters` by `start` seconds if `chapters[i].turns` is omitted).
