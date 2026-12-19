# Shot detection: audit and plan (2026-11-22)

Why the GoalieIQ shot model flags ~100 moments per game hour instead of
"only the shots", what the research says works, and what we're doing next.
Aggregate numbers only; no goalie or team details.

## 1. Where we are

| Round | What changed | Result (whole goalies held out) |
|---|---|---|
| 1 | Frame features + gradient boosting (4 fps, 320x180) | best F1 0.13; 62% found at ~330 extras/h |
| 2 | Video model: R(2+1)D-18 (Kinetics), 2 s clips, 8 fps, 228x128 | F1 0.29; 51% found at ≤60 extras/h |
| 3 | Mirror so the tracked net is always on the left | F1 0.36; 59% at ≤60/h |
| 4 (live) | Same recipe, 98 films / 72.6 h / 1,793 shots / 25 goalies | F1 0.40; 70% at ≤60/h; 80% at ~100/h; 87% at ~220/h |
| 5 | Sharper net-side crop + round 4's mistakes as negatives | **worse** (150 vs 109 extras/h at 80% found, same 60 films) |

Side tests:

- **Frame review:** the confident extras are real attacks and scrambles at the
  tracked net (wide, blocked, goalie-down plays). In one game the broadcast
  shot counter confirmed the tags are complete. The extras are not missed tags.
- **Blind still test:** full-resolution close-ups of the net, 16 real shots vs
  16 near-misses, judged by eye: AUC 0.61, barely better than a coin flip.
- **Audio (AudioSet AST embeddings):** sound alone AUC 0.70. Blended with the
  video score it gives 10–25% fewer extras. Helpful, not decisive.
- **More data:** 6 → 13 → 26 → 78 training films gave F1 0.16 → 0.22 → 0.29 →
  0.36–0.42. Each doubling helps less than the last, and 400 games projects to
  about F1 0.45.

## 2. Why it isn't working

Ranked by likely impact. Items 1–3 are design problems; they would hold back
any amount of data.

1. **Wrong model shape for this task.** We classify isolated 2-second clips
   and slide that classifier over the game every 0.5 s. The precise-event
   spotting literature measures this exact design against the alternative.
   On figure skating, a clip classifier with the same backbone scored 61.8 mAP
   vs 81.0 for a dense model that labels every frame and uses a temporal model
   over long clips. Removing the temporal model alone cost 6.7 mAP, and
   removing both the temporal modules cost 36 (E2E-Spot, ECCV 2022). The
   authors say clip sampling "fails to overcome the large foreground/background
   imbalance" and that precise spotting "requires dense sampling".
2. **The negatives we train on aren't the ones that fool it.** Each shot gets
   ~4 random "no shot" clips, about 100 per hour of film. At scan time the
   model judges ~7,200 moments per hour, and the hard ones (attacks without a
   shot on goal) are almost never in training. So it learned "attack at the
   net" rather than "shot on goal". Dense training labels every frame of every
   sampled clip, so every near-miss in a clip becomes a negative example.
3. **It can't see what decides the call.**
   - **Resolution:** at 228x128 the puck is about a third of a pixel, and the
     goalie is ~15 px tall.
   - **Frame rate:** 8 fps catches only 3–5 frames of a shot.
   - **Context:** the clip ends 0.75 s after the moment, before the rebound,
     freeze, whistle or faceoff that a human tagger uses.
   - **What winners use:** the 2023 SoccerNet ball-action winner used 1280x736
     frames at 12.5 fps for a similarly tiny ball. E2E-Spot lost 5–8 mAP going
     from 224 px to 112 px, even for big-object sports.
4. **Backbone.** A Kinetics 3D CNN at low resolution, re-run on each frame ~4
   times because the windows overlap. The current best practice is an ImageNet
   2D CNN with temporal shifts plus a GRU or encoder-decoder (E2E-Spot,
   T-DEED, which won SoccerNet 2024). It processes each frame once, so it's
   also cheaper per hour of film.
5. **The labels only cover shots on goal.** Wide and blocked attempts are
   unlabelled. At our resolution they look identical, so the model needs the
   aftermath and puck evidence above to separate them. Review's S/D clicks on
   model moments aren't fed back yet, though they are free, human-verified
   near-miss labels.
6. **Round 5 changed three things at once** (crop, resolution, mined
   negatives), so we can't say which one hurt.

What's fine: the dataset and alignment (tags line up with the film), the
whole-goalie cross-validation, the matching tolerance and the report format.
Keep them.

## 3. What others found

- **E2E-Spot** (Hong et al., ECCV 2022):
  - Model: RegNet-Y-200MF with gate/temporal shift modules, then a 1-layer
    bidirectional GRU, with a label for every frame.
  - Training: 100-frame clips at 224 px, foreground weighted 5x, one GPU,
    about 7 GPU-hours.
  - Clip length mattered: 8 frames 73.7 → 100 frames 81.0.
  - https://arxiv.org/abs/2207.10213
- **T-DEED** (Xarles et al., 2024; won SoccerNet Ball Action Spotting 2024):
  the same backbone with an encoder-decoder temporal model; +4 mAP over
  E2E-Spot. https://arxiv.org/abs/2404.05392
- **SoccerNet Ball Action Spotting 2023, 1st place** (tiny ball, broadcast):
  - Input: grayscale 1280x736 at 12.5 fps.
  - Model: an EfficientNetV2-B0 2D encoder over stacked frames, then 3D blocks.
    This "slow fusion" took mAP from 65% to 80%.
  - Training: hard-negative sampling from out-of-fold predictions, focal loss,
    Gaussian-smoothed peak picking.
  - https://github.com/lRomul/ball-action-spotting
- **Hockey specifically** (Vats et al., Waterloo, 2021): 9k NHL broadcast clips,
  R(2+1)D at 256 px. A 4-class clip task reached only F1 ~0.58–0.60 on "Shot",
  and puck location didn't help that class. Clip classification of shots is
  hard even on pro footage. https://arxiv.org/abs/2105.10563
- **Commercial "automatic" hockey data** (Spiideo AutoData) uses dedicated
  cameras, including one behind each net, plus professional breakdown. No
  amateur tool we found reliably auto-tags shots on goal.
  https://www.spiideo.com/news/autodata-for-ice-hockey-the-ultimate-power-play/
- **Net and goalie detection:** HockeyAI has ~2,000 1080p frames with boxes for
  goal, goaltender, puck and players (MIT licence, broadcast).
  https://huggingface.co/datasets/SimulaMet-HOST/HockeyAI

## 4. Plan

**Step 1, now: round 6, a dense spotting model (E2E-Spot recipe).**

- **Input:** 448x252 at 12.5 fps, ~2x round 4's resolution and 1.5x its frame
  rate, still mirrored so the tracked net is on the left.
- **Clips:** 8 seconds (100 frames), so the model sees build-up, shot and
  aftermath.
- **Model:** ImageNet RegNet-Y-200MF with temporal shifts in every block, a
  bidirectional GRU, and a shot/no-shot prediction for every frame (±0.24 s
  around each tag).
- **Training clips:** 40% around tagged shots, 30% around round 4's
  out-of-fold false alarms, 30% random. Labels always come from the tags, so
  sampling can't add label noise.
- **Comparison:** same goalie folds as round 4, compared on the same 60 films
  (folds 1–3) with the same extras/hour metric.
- **Cost:** about $3–5 to cut 12.5 fps copies, plus ~$2–3 per fold.
- **Stop rule:** keep it only if it cuts extras by ≥30% at 70–80% found.

**Result of step 1 (2026-11-22): round 6 failed.** Compared on the same 60
games (folds 1–3), extras per hour:

| Model | Best F1 | at 80% found | at 70% | at 60% |
|---|---|---|---|---|
| Round 4 | 0.42 | 109 | 57 | 35 |
| Round 6 | 0.26 | 492 | 190 | 124 |
| Round 4 + 15% round 6 | 0.43 | 106 | 56 | 36 |

- **Not a timing bug:** averaged around every tagged shot, both models' scores
  peak exactly at the tag. Round 6's peak is just weak: 0.12 vs round 4's 0.58.
- **It memorized:** training loss fell from 0.33 at epoch 7 to 0.09 at epoch 15.
  A model that learned nothing would sit at about 0.44. Held-out games stayed
  poor.
- **Why:** with ~1,400 tagged shots per training fold, a higher-resolution
  per-frame model memorizes clips, rinks and goalies. Round 4's small
  Kinetics-pretrained model, trained briefly at low resolution, generalizes
  better.
- **Lesson:** on this much data, extra capacity and resolution need strong
  regularization, or must be confined to a narrow sub-task. Round 4 stays live.
- **Cost:** ~$9.

**Step 2, now: a full-resolution checker on round 4's flagged moments.**

- Re-judge each flagged moment from a full-resolution crop around the net
  (located with a detector trained on HockeyAI's goal/goaltender boxes), at
  25 fps, 2 s before to 4 s after, with sound.
- Train it on the ~17,500 flagged moments we already have labels for.
- This is the only route where the puck itself is visible (2–3 px at 1080p).

*Feasibility check for step 2 (2026-11-22):* I ran OWLv2
(`google/owlv2-base-patch16-ensemble`, zero-shot, prompts "a hockey goal
net" / "an ice hockey goaltender") on full-resolution frames at 28 flagged
moments from 14 games (720p–1080p, two 640x360, goal cams included).

- **Hit rate:** about 20 of 28 gave a good crop of the tracked net with the
  goalie and the players in front, far more detail than any input so far.
- **Fixable misses:**
  - goal-cam films need no "tracked side" filter;
  - the crop should scale with the net's box, not a fixed size (fisheye goal
    cams);
  - frames with no net in view (scoreboard overlay, ice resurfacing, camera on
    the ads) need a score floor, box-shape checks and the net position from
    neighbouring frames.
- **Speed:** ~0.5 s per frame unbatched. Batch it, or train a small fast
  detector on OWLv2's boxes, before running it on every candidate.

*Step 2 first results (2026-11-23, `ml/video/stage2_modal.py`):* all 17,528
round-4 moments on 98 games.

- **Method:** full-resolution close-ups of the net (t−2 to t+4 s, 160×160),
  described by a frozen Kinetics R(2+1)D. Each signal becomes an out-of-fold
  score, then the scores are stacked (two levels; one classifier on all the
  raw features memorizes).
- **Close-ups alone:** AUC 0.79 overall, 0.70 on round 4's confident moments,
  the same as round 4 there.

| Extras/h | at 80% found | at 70% | at 60% |
|---|---|---|---|
| Round 4 only (98 games) | 110 | 61 | 39 |
| Round 4 + close-up (stacked) | 93 (−15%) | 53 (−13%) | 33 (−15%) |
| Round 4 only (30 games with sound) | 65 | 44 | 27 |
| Round 4 + close-up + sound (stacked) | 46 (−29%) | 30 (−32%) | 21 (−22%) |

With sound finished for every game (88 of 98 have an audio track),
extras/h:

| 88 games with sound | AUC (confident) | at 80% found | at 70% | at 60% | at 50% |
|---|---|---|---|---|---|
| Round 4 only | 0.69 | 120 | 66 | 43 | 27 |
| + sound | 0.77 | 103 | 48 | 31 | 19 |
| + close-up + sound | 0.80 | 87 (−28%) | 43 (−35%) | 25 (−42%) | 15 (−44%) |

**This clears the 30% bar at 70% and below, and nearly at 80%.** The first
real step forward since round 4. Each signal sees something the others
don't: round 4 the play, the close-up the goalie and crease, the sound the
whistle and crowd.

**Fine-tuned close-up model (2026-11-23):**

- **Recipe:** Kinetics R(2+1)D trained on the close-ups, 5 goalie folds,
  round 4's recipe (8 epochs, backbone lr 1e-4, dropout 0.5, random 144 crops
  and ±2-frame jitter). 32 frames from t−1 to t+2.8 s.
- **It generalizes:** on held-out goalies, AUC 0.88, and 0.82 on round 4's
  confident moments. That's better than round 4 alone (0.84 / 0.70).
- **Why it didn't memorize like round 6:** it trains on candidate moments, so
  the negatives are near-misses from the same rinks. The input is a crop of
  the net, so there's little scenery to memorize. And it starts from a
  Kinetics video model and trains briefly.

Final stack on all 98 games (sound used where the game has it), extras/h:

| | AUC (confident) | at 80% found | at 70% | at 60% | at 50% |
|---|---|---|---|---|---|
| Round 4 only | 0.70 | 110 | 61 | 39 | 26 |
| Close-up model alone | 0.82 | 97 | 36 | 21 | 14 |
| **Round 4 + close-ups + sound** | **0.84** | **64 (−42%)** | **29 (−52%)** | **16 (−59%)** | **10 (−62%)** |

How sure it can be (share of all tagged shots found at a given precision):

| Precision | Round 4 | Round 4 + close-ups + sound |
|---|---|---|
| 50% | 9% | 58% |
| 60% | 2% | 38% |
| 70% | 1% | 22% |

There's no ≥90%-precision tier yet, so nothing can be auto-accepted without
a person. The list to check is about twice as clean, though: at 60–70%
found, roughly 1 in 2 to 1 in 3 flagged moments is a real shot, against
1 in 4 to 1 in 5 today.

**In Review (2026-11-23):**

- **How it runs:** "Find shots" asks the shot service for a second opinion
  (`stage2: true`). Round 4 finds the moments. `goalieiq-stage2`'s
  `rescore()` cuts close-ups from the original and adds the game's sound,
  using the final models trained on all 98 games, then stacks them into
  `s2`.
- **Site change:** PR #8. Merging it is the switch; the cloud side is
  deployed and inert without the flag.
- **Live tests:** on 4 real games (camera behind the net, no sound, two side
  cameras), live matched evaluated on 86–96% of keep/drop decisions, at about
  2.6 min and $0.08 per game. Run through the site's own entry point
  (`suggest_shots`) on one game: 3.9 min total, no errors.
- **Still to check:** a run from the deployed site with an admin login after
  merging, and a test on games tagged after the 2026-11-17 export (the only
  truly unseen ones).
- **Honest test, 2026-11-23:** one game tagged after the export, from a goalie
  never seen in training, held out via `ml/data/holdout.json` so it is never
  trained on. Run through the live "Find shots" path over the whole uncut
  game (1.6 h of play, 28 tagged shots):

  | Setting | Moments | Shots found | False alarms |
  |---|---|---|---|
  | Round 4 "Fewer extras" | 144 | 24/28 | 120 |
  | Round 4 "Catch more" | 309 | 24/28 | 284 |
  | **New "Fewer extras"** | **104** | **23/28** | **81** (50/h) |
  | New "Catch more" | 149 | 24/28 | 125 |

  A third fewer false alarms than today's default for one fewer shot. On
  this game the "fewer" threshold landed at 82% found rather than 70%;
  ~50 extras/h there sits on (slightly better than) the cross-validated
  curve. Still ~3.5 false alarms per real shot.
- **Still too many extras for automation** (29/h at 70% found, 64/h at 80%).
  Next levers: sharper close-ups (256 px, 25 fps), more labels
  (W / Shift+W, new games), a camera behind the net.

**Process changes (free):**

- Feed Review's S/D decisions back as labels. Re-export after a few weeks of
  Review use.
- Keep tagging through Video Review with net sides set.
- Tag wide and blocked attempts too. Review now has this: W marks a missed
  shot and Shift+W a blocked one, saved as `period_marks._attempts`.
  Round 6+ training uses them as confirmed near-misses.
- Change one thing per round.

**Hardware option:** a camera behind or above the net (what Spiideo's pro
setup does) makes the shot-on-goal call easy for both people and models.

## 5. Sharper close-ups: tested, not shipped (2026-11-23)

256 px clips at 25 fps, 192 px model input, folds 0–2 (60 games, 944
real shots, 40.9 h). All scores out of fold. Extras per game hour at the
share of tagged shots found:

| scorer | AUC | @80% | @70% | @60% | @50% |
|---|---|---|---|---|---|
| round 4 only | 0.841 | 110 | 58 | 36 | 25 |
| stack, current close-up (live) | 0.905 | 62 | 29 | 17 | 11 |
| stack, sharp close-up | 0.914 | 61 | 27 | 15 | 9 |
| stack, both close-ups | 0.914 | 58 | 26 | 15 | 10 |

The gain is real but small: about 2 fewer extras per hour at 70% found,
roughly 5–10%. Shipping it would take a 2–3 h final training run
(~$10–15) and make every Review double-check slower (crops at twice the
frame rate and larger). Not worth it. The live model stays as it is.

Conclusion: resolution was not the bottleneck. The close-up model already
sees what a full-resolution crop can show. What's left is the labels:
"attack at the net, no shot on goal" has no positive example in training
yet. The next lever is the W / Shift+W attempt tags in Review, then a
camera that sees the net from behind or above.

Modal billed cost at the end of this test: $96.64.

## 6. Retraining on 2.7x the games: tested, not shipped (2026-12-17)

Same stage-2 recipe, retrained on 266 films (4,141 found shots, 40,477 moments) instead of 98.
Round 4 stayed the moment finder. Compared on the 169 film files tagged since 2026-11-17 (104 h,
2,950 tagged shots). The live model never trained on them; v2 is scored out of fold (3 goalie folds).
Extras per hour of film at the share of tagged shots found:

| scorer | AUC | @80% | @70% | @60% | @50% |
|---|---|---|---|---|---|
| round 4 only | 0.844 | 84 | 48 | 32 | 21 |
| live model | 0.921 | 41 | 23 | 14 | 9 |
| v2 (2.7x data) | 0.922 | 42 | 23 | 14 | 8 |
| average of live and v2 | | 37 | 21 | | |

- On goalies neither model trained on (86 films, 29 goalies) v2 has 40 vs 43 at 80% and 23 vs 24
  at 70%. Goalie bootstrap vs live: -8% (-16% to +14%) and -4% (-16% to +9%). A tie.
- Averaging the two: -7% (-13% to 0%) at 70%, -10% (-16% to -1%) at 80%. Real but small.
- The live settings on these games: Fewer extras finds 76.5% with 32.5 extras/h (40% real);
  Catch more finds 85.3% with 70.9 (25% real). The live model generalises as cross-validated.
- 31% of Fewer-extras false alarms are within 15 s of a tagged shot; the rest are spread out, and
  the top fifth of films holds only 31% of them. So there's no small set of bad films to fix.

Conclusion: more ordinary shot tags do not move this recipe. Sharper input (section 5) and more games
(this section) both came back flat. Only 14 missed/blocked marks exist in the new data, so "attack
without a shot on goal" is still untested as a label. A camera at the net is the other open lever.
Don't run this retrain again just because more games were tagged.

Cost: about $90 for goalieiq-train, of which roughly $50 was avoidable: a few films take 10-60 s per
seek over the network, so cutting close-ups took hours per film. Downloading each film first
(`train_modal.local_copy`) took 2.5 min for a film that hadn't finished in 4 hours. Fixed on
the live site too (2026-12-17, goalieiq-stage2): `rescore` downloads the film first and falls back to
the network if that fails. Film 3835's double-check went from 2,351 s to 130-172 s; normal films took
about half as long. Scores are unchanged (14 of 14 repeat runs identical; tiny shifts of up to 0.03
can appear between runs of either version, most likely from different cloud machines).

Scripts: `ml/video/v2.py` (--live, --eval), `ml/video/v2_blend.py`, `ml/video/pull_features.py`.

### 6.1 Shipped 2026-12-18: the two versions averaged (goalieiq-stage2)

The admin asked for the retrained model to go live even though it only tied the live one. Shipped as an
average of the first and the retrained version (mean of the two stacked logits), because the average is the
only variant that measured better: on new games, 21 extras/h at 70% of tagged shots found and 37 at 80%
(live 23 and 42). Cutoffs were set on the new games only (the live model never trained on them; on old games
its scores are too good) and over all tagged shots, including ones no moment covers (`thresholds_avg` in
`stage2/stack_v2.json`: fewer 0.6418, more 0.4262).

Holdout film 2803 (never trained on, window 2 s as in the stored result): Fewer extras: live 23/28 found, 71
extras; average 21/28, 41. Catch more: live 24/28, 113 extras; average 24/28, 75. One film: the gain is
probably larger than it will be on average. Film 1930 was not rerun (no stored moments).

Cost: ~$4 for the final close-up model (`final_closeup_v2.pt`, all 266 films); each "Find shots" run scores
every moment with two close-up models (211 s for 309 moments on 2803).

**Roll back:** delete `/stage2/stack_v2.json` on the volume `goalieiq-ml` (`modal volume rm goalieiq-ml
/stage2/stack_v2.json`). No redeploy needed: the code falls back to the first version when the file is absent.
Each moment also carries `s2_first` and `s2_second` for comparing the two.
