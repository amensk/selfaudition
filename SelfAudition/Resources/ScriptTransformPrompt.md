# Script-to-SelfAudition CSV Prompt

Use this prompt with your preferred LLM:

```text
Convert this screenplay/dialogue into CSV for an iOS self-audition app.

Important:
- The app handles character assignment and start/end line selection in-app.
- Do NOT include scene columns or manual line numbering.

Output only valid CSV with this header:
character,text,cue,pre_delay_ms,post_delay_ms

Rules:
1. One spoken line per row.
2. `character` should be consistent (prefer uppercase names).
3. `text` should contain only spoken dialogue.
4. `cue` should usually be `auto`; use `manual` only when needed.
5. `pre_delay_ms` and `post_delay_ms` are integer milliseconds (default 0).
6. Quote CSV fields when needed.
7. Return CSV only (no markdown, no commentary).
```
