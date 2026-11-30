#!/usr/bin/env node
// Daily Instagram/LinkedIn carousel generator. Research + copy + render, in one script,
// per CLAUDE.md. Confirmed only, never fabricate. Delivery stays MANUAL: this commits
// ready-to-post assets and appends to reports/POST-QUEUE.md, it never posts anything.
//
// Each weekday has its own pillar and series label, so the feed follows the six-pillar
// mix instead of being a court case every day:
//   Mon  CAREER MOVE        career and practical
//   Tue  CASE IN 60         a recent Australian judgment
//   Wed  AI + LAW           a verified AI ruling, incident or regulator statement
//   Thu  THE SHORT ANSWER   practical, what they don't teach you
//   Fri  LAW, EXPLAINED     The Big Case File (two independent sources required)
// If the day's post cannot be verified, a practical post is written instead, so a gap
// in the courts does not mean a gap in the feed. The People and Beyond the Degree pillars
// need real people and real program details, so they stay with a human.
import { readFile, writeFile, readdir, unlink } from "fs/promises";
import { fileURLToPath, pathToFileURL } from "url";
import { dirname, join } from "path";
import { toPlain, dropClosingQuestion, distinctHosts, hostOf } from "./lib/text.mjs";

const __dirname = dirname(fileURLToPath(import.meta.url));
const ROOT = join(__dirname, "..");

const AU_COURT_SITES = [
  "austlii.edu.au",
  "fedcourt.gov.au",
  "hcourt.gov.au",
  "supremecourt.vic.gov.au",
  "countycourt.vic.gov.au",
];

const SIGN_OFF = `Want international legal experience? You have come to the right place.
Lawgistics places Australian law students in legal internships in Kuala Lumpur. Courtroom access, practising lawyers, live matters.
Applications via the link in bio.`;

const DISCLAIMER = "General information only, not legal advice.";

// The run is scheduled for the Australian morning. A fixed +11h is close enough to name
// the Sydney weekday in both AEST and AEDT.
export function auWeekday(date) {
  return new Date(date.getTime() + 11 * 60 * 60 * 1000).getUTCDay();
}

export const PILLARS = {
  career: { label: "CAREER MOVE", kind: "career" },
  case: { label: "CASE IN 60", kind: "case" },
  ai: { label: "AI + LAW", kind: "ai" },
  practical: { label: "THE SHORT ANSWER", kind: "practical" },
  bigcase: { label: "LAW, EXPLAINED", kind: "bigcase" },
};

export function pillarFor(date) {
  const d = auWeekday(date);
  return { 1: PILLARS.career, 2: PILLARS.case, 3: PILLARS.ai, 4: PILLARS.practical, 5: PILLARS.bigcase }[d] || PILLARS.practical;
}

const isCaseKind = (k) => k === "case" || k === "bigcase";

function schemaNote(kind) {
  const caseFields = isCaseKind(kind)
    ? `  "case": {
    "name": "Party v Party",
    "citation": "[YYYY] COURT NN, or the docket or status if there is no citation yet",
    "court": "full court name and division",
    "date": "YYYY-MM-DD",
    "panel": "judge name(s)",
    "category": "Commercial|Criminal|Employment|IP|Media|Regulatory|...",
    "confirmedFacts": ["each fact used, one per line"]
  },
  "citationLine": "<b>Party v Party</b> [YYYY] COURT NN<br>Full court name &middot; DD Month YYYY &middot; judge(s)",
  "learnThis": "one sentence stating the legal PRINCIPLE (not the outcome), no sub-clauses, exam-usable",
  "learnSlideIndex": 4,
`
    : `  "topic": "the subject of the post in a few words",
  "confirmedFacts": ["each fact used that is not general practical advice, one per line"],
`;
  return `Respond with ONLY a single fenced \`\`\`json code block containing valid JSON.

SLIDES are rendered as HTML: in slide fields use HTML entities (&ldquo; &rdquo; &rsquo;
&middot;) rather than raw smart quotes, and <em> for the one emphasised phrase.

CAPTIONS are pasted straight into Instagram and LinkedIn, which take PLAIN TEXT ONLY: no
HTML tags, no entities, no markdown, no asterisks. Use ordinary characters and real line
breaks (\\n). LinkedIn cannot show italics, so write titles in plain words.

NEVER use an em dash anywhere: use a comma, colon or full stop.

The LinkedIn post ends on a clear, confident statement. It never ends with a question,
never asks readers to comment, share or tag anyone.

Shape:
{
  "hasLead": true,
  "reason": "only when hasLead is false: why nothing qualified today",
${caseFields}  "sources": ["every URL you used to verify the facts, the real pages you read"],
  "slides": [
    {"n":1,"size":"lg","statement":"hook sentence with <em>one emphasised phrase</em>","sub":"optional italic subline","swipe":true},
    {"n":2,"size":"md","statement":"short lead-in","body":"<p>1-2 short paragraphs</p>"},
    {"n":3,"size":"md","statement":"short lead-in","body":"<p>...</p>"},
    {"n":4,"size":"md","statement":"short lead-in","body":"<p>...</p>"},
    {"n":5,"size":"lg","statement":"the single most striking line"},
    {"n":6,"size":"md","statement":"the takeaway","body":"<p>what a law student or junior lawyer should do with this</p>","dark":true}
  ],
  "captions": {
    "instagram": "plain text, thought-leadership register: state a view, draw the broader lesson, short declarative sentences",
    "linkedin": "plain text, longer form, a hook line that stands alone, then short paragraphs, ending on a statement"
  },
  "hashtags": "#auslaw #space-separated #lowercase",
  "altText": "one sentence describing the carousel for accessibility"
}
Every fact must trace to one of the sources. If nothing is both real and verifiable, set
hasLead to false and say why. Do not force a weak or unconfirmed post.`;
}

const HOUSE = `Write a 6-slide carousel in Niamh's house style: Playfair serif statements with one
italicised phrase each, short sentences, one idea per slide, no jargon, at most about 35
words a slide, no page numbers, no calls to comment. The audience is Australian law
students and early-career lawyers: every post answers "why does a law student care".`;

function casePrompt() {
  return `Find the most significant Australian court judgment published in the last 1-5 business
days: Federal Court, Full Federal Court, High Court, Supreme Court of Victoria (including
the Court of Appeal), or County Court of Victoria. Where there is a genuine choice, prefer
commercial and corporate law (contract, banking and finance, corporations, competition and
consumer, insolvency, employment, IP, media and defamation, sports and entertainment
contracts, regulatory enforcement) over criminal law. Verify every fact against the primary
judgment or an official court listing.

${HOUSE} The slides read as hook / facts / issue / ruling / the court's own words (a quote
only if you read it in the judgment) / why it matters.

${schemaNote("case")}`;
}

function bigCasePrompt() {
  return `It is Friday: find a current, legally substantive, pop-culture-adjacent legal story for
"The Big Case File": a sports contract dispute, high-profile defamation case, band
royalties fight, influencer ad-compliance action, brand dispute, or a corporate collapse
with public interest. Prefer a commercial angle over a celebrity criminal trial.

This MUST be real and current. Confirm it in AT LEAST TWO INDEPENDENT SOURCES from
different publishers (a court record or judgment counts as one), and list them all in
"sources". Because this names real people, state nothing about anyone's conduct or
character beyond what both sources directly report. Defamation risk is real.

${HOUSE} The slides read as hook / facts / issue / ruling or current status / a striking
line / why it matters.

${schemaNote("bigcase")}`;
}

function practicalPrompt(label) {
  const career = label === "CAREER MOVE";
  return `Write a ${career ? "career" : "practical"} post for the series "${label}".
${career
    ? "Topic: getting hired and getting ahead in the Australian legal profession: applications, clerkships and graduate programs (general advice only), interviews, CVs and cover letters, first-year survival, choosing a practice area."
    : "Topic: what law school does not teach you: billing and time recording, email and drafting habits, court etiquette, working with a supervising partner, networking, file management."}

Choose ONE specific, useful idea and teach it plainly. Practical advice in your own words
needs no source. But any FACT (a rule, a court practice note, a figure, a date, a program
name, an organisation) must come from a source you read, listed in "sources". Never invent
statistics, deadlines, firm names, quotes, people or testimonials. Do not state
application dates: those belong to The Job Board and need live listings.

${HOUSE}

${schemaNote("practical")}`;
}

function aiPrompt() {
  return `Write an "AI + LAW" post about one real, recent development: a court ruling or practice
note on AI, a lawyer sanctioned for citing invented cases, a regulator or law society
statement, or a notable legal AI tool's documented capability or limit. Prefer Australian
developments, then the UK, US or Singapore.

It must be verified: use the primary document (judgment, practice note, official statement)
or at least two independent reputable reports, and list them in "sources". Nothing
speculative, no predictions presented as fact, no unsourced claims about what AI can do.

${HOUSE}

${schemaNote("ai")}`;
}

function promptFor(pillar) {
  if (pillar.kind === "case") return casePrompt();
  if (pillar.kind === "bigcase") return bigCasePrompt();
  if (pillar.kind === "ai") return aiPrompt();
  return practicalPrompt(pillar.label);
}

// What a post must have before it is used. Anything that fails is treated like
// "no lead": the backup post is written instead of publishing something thin.
export function problemsWith(result, pillar) {
  const out = [];
  if (!result || !result.hasLead) return [`no lead: ${(result && result.reason) || "not specified"}`];
  if (!Array.isArray(result.slides) || result.slides.length !== 6) out.push("expected exactly 6 slides");
  if (!result.captions || !result.captions.instagram || !result.captions.linkedin) out.push("captions missing");
  const hosts = distinctHosts(result.sources);
  if (pillar.kind === "bigcase" && hosts.length < 2) out.push(`The Big Case File needs two independent sources, got ${hosts.length}`);
  if (pillar.kind === "ai" && hosts.length < 1) out.push("no source given");
  if (isCaseKind(pillar.kind) && (!result.case || !result.case.name || !result.learnThis)) out.push("case details or learning line missing");
  return out;
}

export function captionsFor(result, pillar) {
  const ig = [dropClosingQuestion(toPlain(result.captions.instagram))];
  // the sign-off goes on case posts (and Beyond the Degree, which a human writes)
  if (isCaseKind(pillar.kind)) ig.push(SIGN_OFF);
  ig.push(DISCLAIMER, toPlain(result.hashtags || ""));
  const linkedin = [dropClosingQuestion(toPlain(result.captions.linkedin)), DISCLAIMER].join("\n\n");
  return { instagram: ig.filter(Boolean).join("\n\n"), linkedin, altText: toPlain(result.altText || "") };
}

function citationFor(result, pillar) {
  if (isCaseKind(pillar.kind) && result.citationLine) return result.citationLine;
  const hosts = distinctHosts(result.sources).slice(0, 2);
  return hosts.length ? `Sources: ${hosts.join(" &middot; ")}` : "";
}

export async function run({ research, renderSlides, now = new Date(), root = ROOT }) {
  const iso = now.toISOString().slice(0, 10);
  const planned = pillarFor(now);
  const backup = planned.label === "THE SHORT ANSWER" ? PILLARS.career : PILLARS.practical;

  let pillar = planned;
  let result = null;
  const notes = [];
  for (const p of [planned, backup]) {
    pillar = p;
    try {
      result = await research({
        system:
          "You are researching and drafting for a real Instagram/LinkedIn account read by Australian law students and early-career lawyers. Confirmed facts only, sourced, never invented.",
        prompt: promptFor(p),
        allowedDomains: p.kind === "case" ? AU_COURT_SITES : undefined,
        maxUses: 12,
      });
    } catch (err) {
      result = null;
      notes.push(`${p.label}: ${err.message}`);
      continue;
    }
    const problems = problemsWith(result, p);
    if (!problems.length) break;
    notes.push(`${p.label}: ${problems.join("; ")}`);
    result = null;
  }
  if (!result) {
    console.log("No post today.\n" + notes.map((n) => "- " + n).join("\n"));
    return { posted: false, notes };
  }
  if (pillar !== planned) console.log(`Today's post (${planned.label}) could not be verified, so the backup (${pillar.label}) was written instead.\n- ${notes.join("\n- ")}`);

  const kicker = pillar.label;
  const cite = citationFor(result, pillar);
  const learnHtml = isCaseKind(pillar.kind) && result.learnThis ? `<div class="learn"><b>Learn this:</b> ${result.learnThis}</div>` : "";
  const defs = result.slides.map((s) => {
    let inner = `<div class="statement ${s.size === "lg" ? "lg" : "md"}">${s.statement}</div>`;
    if (s.sub) inner += `<div class="sub">${s.sub}</div>`;
    if (s.body) inner += `<div class="body">${s.body}</div>`;
    if (learnHtml && s.n === result.learnSlideIndex) inner += learnHtml;
    return { slug: `slide${s.n}`, kicker, inner, cite, dark: !!s.dark, swipe: !!s.swipe };
  });

  const outDir = join(root, "reports", "assets", iso);
  await renderSlides(defs, outDir);
  for (const f of await readdir(outDir)) if (f.endsWith(".html")) await unlink(join(outDir, f));

  const { instagram, linkedin, altText } = captionsFor(result, pillar);
  const c = result.case || {};
  const title = isCaseKind(pillar.kind) ? `${c.name}, ${c.citation}` : toPlain(result.topic || pillar.label);
  const sources = (result.sources || []).map((u) => `- ${u}`).join("\n");
  const swapNote = pillar !== planned ? `\n**Note:** today was meant to be ${planned.label}, but it could not be verified, so this is the backup post.\n` : "";

  const kit = `# Posting Kit, ${iso}: ${pillar.label}${pillar.kind === "bigcase" ? " (The Big Case File)" : ""}
${swapNote}
**Post:** ${title}
${isCaseKind(pillar.kind) ? `**Court:** ${c.court}, ${c.date}${c.category ? `\n**Category:** ${c.category}` : ""}\n` : ""}**Sources used for verification:**
${sources}

Upload the slides in order (slide1.png to slide6.png).

**Instagram caption (copy and paste):**

${instagram}

**Alt text:** ${altText}

---

**LinkedIn post (copy and paste):**

${linkedin}

---

**Verify before posting:** check every fact above against the sources listed. This kit was compiled by an automated research pass, not a lawyer.
`;
  await writeFile(join(outDir, "POSTING-KIT.md"), kit);

  const facts = (c.confirmedFacts || result.confirmedFacts || []).map((f) => `- ${toPlain(f)}`).join("\n");
  const brief = `# Lawgistics Daily, ${iso}

**Series:** ${pillar.label}${pillar.kind === "bigcase" ? " (The Big Case File)" : ""}
${swapNote}
## ${isCaseKind(pillar.kind) ? "Lead case" : "Topic"}

**${title}**
${isCaseKind(pillar.kind) ? `${c.court}, ${c.date}${c.panel ? `, ${c.panel}` : ""}\nCategory: ${c.category}\n` : ""}
## Sources

${sources}

## Confirmed facts

${facts || "- (general practical advice only)"}
${isCaseKind(pillar.kind) ? `\n## Learning line\n\nLearn this: ${toPlain(result.learnThis)}\n` : ""}
## Carousel

See \`assets/${iso}/\` for slides and the posting kit. Generated by
\`automation/daily-carousel.mjs\`, an automated research pass, not a lawyer.
Verify against the sources before publishing.

---
*${DISCLAIMER}*
`;
  await writeFile(join(root, "reports", `${iso}-daily-court-intelligence.md`), brief);

  const queuePath = join(root, "reports", "POST-QUEUE.md");
  const queue = await readFile(queuePath, "utf8");
  const row = `| ${iso} | ${pillar.label}: ${title.replace(/\|/g, "/")} | reports/assets/${iso}/slide*.png | READY, generated by daily automation, verify before posting |\n`;
  await writeFile(queuePath, queue.trimEnd() + "\n" + row);

  console.log(`Generated ${pillar.label} post for ${iso}: ${title}`);
  return { posted: true, pillar: pillar.label, swapped: pillar !== planned, sources: distinctHosts(result.sources).map(hostOf) };
}

async function main() {
  const { research } = await import("./lib/research.mjs");
  const { renderSlides } = await import("./lib/render.mjs");
  await run({ research, renderSlides });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((err) => {
    console.error("daily-carousel failed:", err);
    process.exit(1);
  });
}
