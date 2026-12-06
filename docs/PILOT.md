# Pilot protocol

Every course and case page says that no learner has tried it. This page is
how that changes: what a pilot measures, who takes part, what is recorded,
and what each result decides. It does not replace the per-case needs in
`projects/<p>/case/case.toml [pilot]`; it is the procedure they plug into.

## What a pilot can and cannot tell us

A pilot with a handful of people finds problems: where learners get stuck,
which hints fail, whether the time estimates are wrong by a factor of two,
whether the rubric means the same thing to two raters. It cannot show that
a course teaches better than another course, and its numbers are not
effect sizes. Report them as counts and observations ("3 of 4 learners
stopped at milestone 2 for over an hour"), never as rates with decimals.

## Scope of the first pilot

docs/COURSES_PLAN.md §8 plans 3 to 5 learners for a course slice and 2 to 3
for cases. Start with what is cheapest to run and most likely to change the
design:

1. **One base-env case** (`heat` or `dualad`): runs offline with
   `--sandbox=none`, needs only the base environment.
2. **The Poisson capstone**, with a learner who has finished units 31 to 34:
   it tests whether the least-scaffolded case is too little scaffolding.
3. **The first units of Core Julia** for the course slice, to measure the
   time estimate the landing page shows.

## Roles

| Role | Does | Must not |
|---|---|---|
| Learner | works from the brief and `tutor` output only | see the reference study, the report fixtures or another learner's work |
| Observer | records time, stuck points and every check output; answers only questions about the tools | explain the numerical method, or hint beyond the tool's own hints |
| Rater (instructor) | scores the finished report with the case's rubric | see the time data or the observer's notes before scoring |
| Second rater | scores a subset independently | discuss scores before both are written down |

One person can be observer for one learner and rater for another, never
both for the same learner.

## Before the session

* Written consent: what is recorded, that it is stored without names
  (learner A, B, ...), who sees it, and that the learner can stop and
  withdraw their data at any time. If the learners are students at an
  institution, check whether its ethics review applies before recruiting.
* A clean machine or account: `Start Core Julia` (docs/START_CORE.md), then
  `tutor case start <case> work/case`. Record the setup time separately;
  it is not part of the case.
* A short background questionnaire: prior Julia, prior numerical methods
  (which of units 30 to 36 or equivalent), and a self-rating of confidence
  in the case's topic, 1 to 5.

## During the session

Record, per milestone:

* start and end time, and breaks;
* every `tutor case check` output, saved as text (copy the terminal);
* every claim-checker finding code in the report milestone;
* every point where the learner was stuck for more than 10 minutes: what
  they were trying, what they read, what got them moving;
* hints used (`tutor explain --hints=N`) and whether the hint helped;
* the committed estimate (`.tutor-estimates.toml`) and whether it was
  committed before the first study check.

Think-aloud is optional; if used, use it for every learner in that pilot.

## After the session

* **Rubric scoring, blind.** The rater scores the report with the rubric in
  `case.toml`. A second rater scores at least a third of the reports. Where
  the two differ by more than one level on any step, both write one
  sentence on why; that sentence goes into the rubric revision, not into a
  reconciled score.
* **Transfer task.** The unseen problem from the case's `[pilot] needs`,
  within a week, without the case's code. Scored on the same rubric steps
  the case emphasises.
* **A five-minute debrief:** what was hardest, what the learner would cut,
  which hint or message was confusing (quote it).

## Decision rules

Each case's `[pilot] needs` states its own rule (for Poisson: unable to
finish milestone 2 in two sessions, or the lowest rubric level on method or
verification in the transfer task, means the scaffolding is revised). In
addition, for every case and unit:

* a check message or hint that two learners misread is rewritten;
* a stuck point that two learners hit gets a hint, a docstring change or a
  given function;
* a measured time outside the landing page's estimated range replaces the
  estimate, and the page says how many learners it came from;
* two raters more than one level apart on the same step for two reports
  means that rubric row is rewritten.

## What changes on the site

Only measured results replace a "not measured" or "not tried with learners
yet" sentence, and the replacement says how many learners it rests on and
when. The tests that pin those labels (`test/course_tests.jl` on the time
estimate, `web/src/site.test.ts` on the homepage) change in the same PR as
the data that justifies the new wording.

## Known limits

Few learners, who volunteered, observed by people who built the course:
expect them to be more motivated and more persistent than a typical
learner, and expect the observer to influence them. Say so wherever pilot
numbers appear.
