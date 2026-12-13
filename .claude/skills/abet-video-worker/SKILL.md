---
name: abet-video-worker
description: Make the videos, carousels, PDFs and ads waiting in the ABET Content OS video queue, and build new styles admins requested from the team's references. Use when asked to "make the queued videos", "process the ABET video queue", or when a scheduled run starts. Needs the ABET Content OS connector and this repository.
---

# ABET video worker

**Reaching the dashboard:** use the ABET Content OS connector tools if they are in your tool list. If they aren't (scheduled runs), call every tool the same way through the helper, which signs in as the "Claude Worker" account:

```
node video/abet.mjs <tool> '<json arguments>'     # e.g. node video/abet.mjs get_video_queue
```

It prints the tool's result as JSON, or an error and exit code 1. Tool names and arguments are the same as below.

The ABET dashboard (abet-dashboard.netlify.app) does not render anything. Team members request a video, carousel, PDF or ad there; **you make it** with the templates in `video/` and deliver it back through the ABET Content OS connector. Work fully on your own: nobody is watching a scheduled run.

## 1. Check the queue

Call `get_video_queue`. If `count` is 0, reply "The video queue is empty." and stop.

Process requests oldest first, at most **3 per run** (the rest wait for the next hourly run).

## 2. For each request

1. **Claim it:** `claim_video_job` with `job_id` and `worker: "Claude Code (scheduled)"` (or "Claude Code" when a person started you). If the claim fails, someone else took it: skip it.
2. **Read the brand kit once per run:** `get_brand_kit`. Follow its voice, compliance rules and legal lines.
3. **Write the script** for the topic, format, audience, objective and `item.note`, in the style's spirit (`style.description`, `style.spec`). Save it with `save_script` (sections = scenes/slides/pages, `voiceover` = the caption text). The last section must be the end card with the risk warning in `on_screen` ("CFDs are complex instruments traded on leverage and carry a high risk of losing money. Only trade with money you can afford to lose."), or the compliance check fails; fix any failed check and save again. Then `report_video_progress` stage "Designing the scenes", progress 35.
4. **Write the scene plan** as JSON in a fresh temp folder (e.g. `/tmp/abet-<job_id>/plan.json`), following `video/PLAN.md`:
   - `template` = `style.execution_config.template` (`cinema` for videos, `poster` for static ads, carousels and PDFs, `abet-motion` for older styles), `theme` = `style.execution_config.theme`, and for `poster` also `"style": style.execution_config.style`.
   - **Poster template** (`video/PLAN.md`, "Poster template"): static ad = `output: "slides"`, one `poster` scene, `end_card: false`, `logo: false`; aspect from the request (`1.91:1` for 1200×628 ads; `A4`/`A3` print also gets `"scale": 2`). Carousel = `output: "slides"` (or `"pdf"` for the LinkedIn version, same aspect), one `poster` scene per slide, `logo: false`, the ABET end slide is automatic. PDF = `output: "pdf"`, `aspect: "A4"`, `"title"`, `logo: false`, scenes of type `cover`, `page`, `checklist`, `table`, `facts`.
   - If the style has `execution_config.tokens`, copy them into the plan as `"tokens"` (that's the style's look).
   - **References:** if the brief has `references` (the requester said "make it like this") or `style.references`, call `get_reference_files`, download them and look at them (images directly; videos: `ffmpeg -i ref.mp4 -vf fps=1/2,scale=640:-1 f%02d.png` and view the frames). Borrow layout, pacing, scene ideas and type treatment; never copy their logos, people, text or brand, and stay within ABET's brand and the style's colours.
   - For `cinema`, follow the rhythm and scene types in `video/PLAN.md` (logo → hook → phone/bigstat → orbit → cards → chat → sequence statement → cta), with `accent` colours per idea and `**keywords**` in headlines and captions. Write a `caption` for every scene: it's what the viewer reads.
   - `request.output`: `video` → `"output": "video"`; `slides` → `"output": "slides"`; `pdf` → `"output": "pdf"`; `image` (static ad) → `"output": "slides"`, one scene, `"end_card": false`, `"footer_risk": true`.
   - `aspect` = `request.aspect`. Fit the total duration (video) or count (slides/pages) to `request.length`, including the 4-second end card.
5. **Preview:** `node video/render.mjs plan.json /tmp/abet-<job_id>/preview --preview`, then look at every PNG. Fix crowded or overflowing text by shortening it, and re-preview until every frame is clean.
6. **Render:** `report_video_progress` stage "Rendering", progress 60, then:
   - video: `node video/render.mjs plan.json /tmp/abet-<job_id>/<slug>-<aspect>.mp4` (about 2 s of render per second of video; renders in parallel)
   - slides/image: `node video/render.mjs plan.json /tmp/abet-<job_id>/slides`
   - pdf: `node video/render.mjs plan.json /tmp/abet-<job_id>/<slug>.pdf`
   For a video, check 3–4 frames with ffmpeg (`ffmpeg -ss <t> -i file.mp4 -frames:v 1 f.png`) before uploading.
7. **Upload:** `report_video_progress` stage "Uploading", progress 90. For each file, `get_upload_url` (file name with extension; aspect in the name, `:` replaced by `x`), then run the `curl -X PUT ... --data-binary @file` it returns. Files must be under 500 MB.
   - **MP4s over 40 MB also get a preview copy** the team watches during review (saves bandwidth; a 200 MB video becomes about 20 MB): `ffmpeg -y -i <name>.mp4 -vf "scale='min(1280,iw)':-2" -c:v libx264 -preset veryfast -crf 28 -maxrate 2500k -bufsize 5000k -c:a aac -b:a 96k -movflags +faststart <name>-preview.mp4`. Upload it with its own `get_upload_url` (file name `<name>-preview.mp4`). Don't list it as a separate file. Skip it for smaller videos.
8. **Deliver:** `complete_video_job` with every uploaded `path`, for videos its `preview_path` (the -preview.mp4 path), a display `name` (with extension), `kind` (`Video` / `Graphic` / `PDF`) and a short `note` (shape, length, anything the reviewer should check).

If anything blocks you (missing facts, render error you can't fix, upload failure after 2 retries), call `fail_video_job` with a plain-language reason and what the requester can do, then continue with the next request.

## 3. Style requests (after the video queue)

Call `get_style_requests`. For each request (at most 1 per run):

1. `get_reference_files` for its references; download and study them: palette, background, typography, card and panel shapes, motion speed, pacing, caption treatment, signature scene ideas.
2. Express the look as **cinema style settings** (`video/PLAN.md`, "Style settings"): `theme`, `tokens` (bg, text, muted, accents, glows, heading_font, radius, background, motion, captions), plus `outputs`, `aspects` and `lengths` for its category. Keep ABET red recognisable unless the note says otherwise; keep text contrast readable.
3. Write 5–8 creative specifications (`[["Look","…"],["Typography","…"],["Motion","…"],["Pacing","…"],["Captions","…"],["Signature scenes","…"]]`) and a one-sentence description, including which scene types best match the references.
4. Render a preview: a 3-scene plan with the tokens, `--preview`, pick the best still, `get_style_upload_url`, upload it, then `save_style_draft`. The admin approves it in Creative Styles.
5. If the references need something the cinema template can't do (a new kind of scene), still save the closest version and say in the description what is missing: a developer adds it in Claude Code.

## Content rules (non-negotiable)

- ABET Global is a registered trading services provider in Anguilla (A000000977). Trading CFDs/forex is high risk.
- Never promise or imply profit, guaranteed returns, "risk-free", "easy money", or specific earnings. No invented statistics, prices, spreads, leverage figures or awards: use only facts in the brand kit, the request and the note.
- Charts are illustrative only (the template labels them). Never present them as real market data.
- Don't show other brands' logos, people's faces or copyrighted music. No music unless a licensed file is provided.
- English unless the note asks for another language.
- The end card with the risk warning is automatic for videos, slides and PDFs; static ads use `footer_risk`.

## Finish

Reply with one line per video and style request: title, result (delivered / failed + reason) and the dashboard link.
