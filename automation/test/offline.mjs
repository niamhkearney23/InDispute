// Offline tests for the daily generator: no API key, no browser, no network, no cost.
// The research step is replaced by canned answers shaped like real ones, including the
// faults seen in real runs (HTML in captions, a closing question, one source on a Friday).
//   node test/offline.mjs
import { mkdtemp, mkdir, writeFile, readFile, readdir } from "fs/promises";
import { tmpdir } from "os";
import { join } from "path";
import { run, pillarFor, auWeekday } from "../daily-carousel.mjs";
import { toPlain, dropClosingQuestion, distinctHosts } from "../lib/text.mjs";
import { extractJson } from "../lib/research.mjs";

let pass = 0, fail = 0;
const ok = (c, l, x = "") => { c ? pass++ : fail++; console.log((c ? "  PASS " : "  FAIL ") + l + (c ? "" : "   <- " + x)); };

// a date that is the given Sydney weekday (1 = Monday) at 6am AEDT
const auDay = (wd) => { for (let d = 1; d <= 7; d++) { const t = new Date(Date.UTC(2026, 10, 29 + d, 19, 0)); if (auWeekday(t) === wd) return t; } };

const slides = (n = 6) => Array.from({ length: n }, (_, i) => ({ n: i + 1, size: i === 0 ? "lg" : "md", statement: `Slide ${i + 1} with <em>emphasis</em>`, body: "<p>Body text.</p>" }));
const BASE = {
  hasLead: true,
  slides: slides(),
  captions: {
    instagram: "Cher&rsquo;s royalties case is <i>still</i> going.<br>A view, stated plainly.",
    linkedin: "A 1978 settlement is still in court.\n\nThe point is characterisation &mdash; define the right first.\n\nIt matters for every royalty clause. Which approach gives more certainty?",
  },
  hashtags: "#auslaw #copyright",
  altText: "Six slides about a royalties case &amp; what it teaches.",
};
const CASE = {
  ...BASE,
  case: { name: "Smith v Jones", citation: "[2026] FCA 1", court: "Federal Court of Australia", date: "2026-11-27", category: "Commercial", confirmedFacts: ["A fact."] },
  citationLine: "<b>Smith v Jones</b> [2026] FCA 1",
  learnThis: "The written contract is the starting point.",
  learnSlideIndex: 4,
  sources: ["https://www.judgments.fedcourt.gov.au/judgments/x"],
};
const PRACTICAL = { ...BASE, topic: "Recording time in six minute units", confirmedFacts: [], sources: [] };

async function fresh() {
  const root = await mkdtemp(join(tmpdir(), "daily-"));
  await mkdir(join(root, "reports"), { recursive: true });
  await writeFile(join(root, "reports", "POST-QUEUE.md"), "| Date | Post | Assets | Status |\n|---|---|---|---|\n");
  return root;
}
const fakeRender = async (defs, outDir) => {
  await mkdir(outDir, { recursive: true });
  for (const d of defs) await writeFile(join(outDir, d.slug + ".png"), "png");
  await writeFile(join(outDir, "slide1.html"), JSON.stringify(defs));
  fakeRender.last = defs;
};
// answers in order: the first call is the day's post, the second the backup
const scripted = (...answers) => { const calls = []; const fn = async (args) => { calls.push(args); const a = answers[calls.length - 1]; if (a instanceof Error) throw a; return a; }; fn.calls = calls; return fn; };
const kitOf = async (root, date) => readFile(join(root, "reports", "assets", date.toISOString().slice(0, 10), "POSTING-KIT.md"), "utf8");
const section = (kit, name) => kit.split(`**${name}`)[1].split("---")[0];

console.log("\n== text clean-up");
ok(toPlain("Cher&rsquo;s <i>I Got You Babe</i>") === "Cher’s I Got You Babe", "HTML entities and tags become plain text", toPlain("Cher&rsquo;s <i>I Got You Babe</i>"));
ok(!/\u2014/.test(toPlain("one &mdash; two \u2014 three")), "em dashes never survive");
ok(dropClosingQuestion("A point.\n\nThe end. What do you think?\n\n#auslaw") === "A point.\n\nThe end.\n\n#auslaw", "a closing question is removed and the hashtags kept", JSON.stringify(dropClosingQuestion("A point.\n\nThe end. What do you think?\n\n#auslaw")));
ok(dropClosingQuestion("Is it? Yes. It is settled.") === "Is it? Yes. It is settled.", "a question in the middle of a post is left alone");
ok(dropClosingQuestion("First.\n\nAgree? Thoughts?") === "First.", "a paragraph made only of questions goes entirely");
ok(distinctHosts(["https://www.abc.net.au/a", "https://abc.net.au/b", "https://www.smh.com.au/c"]).length === 2, "sources from one publisher count once");
ok(extractJson('Here you go:\n```json\n{"a":1}\n```') .a === 1 && extractJson('noise {"b":2} noise').b === 2, "JSON is found in a fence or bare");

console.log("\n== the week has a shape");
const labels = [1, 2, 3, 4, 5].map((d) => pillarFor(auDay(d)).label);
ok(JSON.stringify(labels) === JSON.stringify(["CAREER MOVE", "CASE IN 60", "AI + LAW", "THE SHORT ANSWER", "LAW, EXPLAINED"]), "Mon to Fri: career, case, AI, practical, Big Case File", JSON.stringify(labels));
ok(labels.filter((l) => /CASE|EXPLAINED/.test(l)).length === 2, "cases are two days in five, not every day");

console.log("\n== a case day (Tuesday)");
{
  const root = await fresh(); const day = auDay(2);
  const r = await run({ research: scripted(CASE), renderSlides: fakeRender, now: day, root });
  const kit = await kitOf(root, day);
  const li = section(kit, "LinkedIn post (copy and paste):**");
  const ig = section(kit, "Instagram caption (copy and paste):**");
  ok(r.posted && r.pillar === "CASE IN 60", "posts as CASE IN 60");
  ok(fakeRender.last.every((d) => d.kicker === "CASE IN 60"), "every slide carries the series label");
  ok(fakeRender.last[3].inner.includes("Learn this:"), "the learning line is on the case slide");
  ok(!/&[a-z]+;|<\/?[a-z]+>/i.test(li + ig), "no HTML or entities in either caption", (li + ig).match(/&[a-z]+;|<\/?[a-z]+>/i));
  ok(!/\?\s*$/.test(li.replace(/General information only, not legal advice\.\s*$/, "").trim()), "the LinkedIn post no longer ends with a question");
  ok(/General information only, not legal advice\./.test(li), "the LinkedIn post carries the disclaimer");
  ok(/Kuala Lumpur/.test(ig) && /General information only/.test(ig), "the Instagram caption carries the sign-off and disclaimer");
  ok(!/\u2014/.test(kit), "no em dashes anywhere in the kit");
  const files = await readdir(join(root, "reports", "assets", day.toISOString().slice(0, 10)));
  ok(!files.some((f) => f.endsWith(".html")), "intermediate HTML is cleaned up");
  const q = await readFile(join(root, "reports", "POST-QUEUE.md"), "utf8");
  ok(/CASE IN 60: Smith v Jones/.test(q), "the queue says which series it is");
}

console.log("\n== Friday with only one source");
{
  const root = await fresh(); const day = auDay(5);
  const oneSource = { ...CASE, sources: ["https://www.musicbusinessworldwide.com/a", "https://musicbusinessworldwide.com/b"] };
  const research = scripted(oneSource, PRACTICAL);
  const r = await run({ research, renderSlides: fakeRender, now: day, root });
  ok(r.posted && r.swapped && r.pillar === "THE SHORT ANSWER", "a Big Case File on one publisher is not used; the practical backup is posted", JSON.stringify(r));
  const kit = await kitOf(root, day);
  ok(/could not be verified, so this is the backup post/.test(kit), "the kit says it is the backup");
  ok(!/Kuala Lumpur/.test(kit), "a practical post does not carry the internship sign-off");
  ok(research.calls[0].allowedDomains === undefined && /TWO INDEPENDENT SOURCES/.test(research.calls[0].prompt), "the Friday prompt asks for two independent sources");
}

console.log("\n== Friday with two publishers");
{
  const root = await fresh(); const day = auDay(5);
  const two = { ...CASE, sources: ["https://www.abc.net.au/news/x", "https://www.theguardian.com/y"] };
  const r = await run({ research: scripted(two), renderSlides: fakeRender, now: day, root });
  ok(r.posted && !r.swapped && r.pillar === "LAW, EXPLAINED", "two independent publishers: The Big Case File runs", JSON.stringify(r));
}

console.log("\n== no judgment could be verified (the 20, 26 and 30 November case)");
{
  const root = await fresh(); const day = auDay(2);
  const research = scripted({ hasLead: false, reason: "nothing verifiable in the window" }, PRACTICAL);
  const r = await run({ research, renderSlides: fakeRender, now: day, root });
  ok(r.posted && r.pillar === "THE SHORT ANSWER", "the day still gets a post", JSON.stringify(r));
  ok(research.calls[0].allowedDomains && research.calls[0].allowedDomains.includes("fedcourt.gov.au"), "the case search stays on court sites");
  ok(/1-5 business\s+days/.test(research.calls[0].prompt), "the case search looks a little further back");
}

console.log("\n== the research call itself fails (the 25 November crash)");
{
  const root = await fresh(); const day = auDay(2);
  const r = await run({ research: scripted(new Error("Expected double-quoted property name"), PRACTICAL), renderSlides: fakeRender, now: day, root });
  ok(r.posted && r.pillar === "THE SHORT ANSWER", "a crash on the main post falls back instead of ending the day", JSON.stringify(r));
}

console.log("\n== both fail");
{
  const root = await fresh(); const day = auDay(3);
  const r = await run({ research: scripted({ hasLead: false, reason: "a" }, { hasLead: false, reason: "b" }), renderSlides: fakeRender, now: day, root });
  const q = await readFile(join(root, "reports", "POST-QUEUE.md"), "utf8");
  ok(!r.posted && !/READY/.test(q), "nothing is written, so the workflow's 'no output' check fails the run loudly");
}

console.log("\n== a practical post on Thursday backs up with a career post");
{
  const root = await fresh(); const day = auDay(4);
  const r = await run({ research: scripted({ hasLead: false, reason: "x" }, PRACTICAL), renderSlides: fakeRender, now: day, root });
  ok(r.posted && r.pillar === "CAREER MOVE", "a different series is used as the backup", JSON.stringify(r));
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
