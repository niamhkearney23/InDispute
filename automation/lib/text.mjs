// Small, pure helpers for turning the model's output into text a person can paste.
// Kept separate from the generator so they can be tested without a network or a browser.

const NAMED = {
  amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ",
  rsquo: "’", lsquo: "‘", rdquo: "”", ldquo: "“",
  middot: "·", rarr: "→", larr: "←", hellip: "…",
  ndash: "\u2013", mdash: "\u2014", bull: "\u2022", eacute: "\u00E9", copy: "\u00A9",
};

export function decodeEntities(s) {
  return String(s || "")
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
    .replace(/&#(\d+);/g, (_, d) => String.fromCodePoint(parseInt(d, 10)))
    .replace(/&([a-z]+);/gi, (m, n) => (n.toLowerCase() in NAMED ? NAMED[n.toLowerCase()] : m));
}

// LinkedIn and Instagram take plain text. HTML tags and entities paste in literally
// ("Cher&rsquo;s", "<i>I Got You Babe</i>"), so captions are always flattened here.
export function toPlain(html) {
  let t = String(html || "")
    .replace(/\r\n/g, "\n")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/p>\s*<p[^>]*>/gi, "\n\n")
    .replace(/<\/?(p|div)[^>]*>/gi, "\n")
    .replace(/<[^>]+>/g, "");
  t = decodeEntities(t);
  t = t.replace(/\s*\u2014\s*/g, ", "); // house rule: no em dashes, ever
  t = t.replace(/[ \t]+\n/g, "\n").replace(/\n{3,}/g, "\n\n");
  return t.trim();
}

const isHashtagLine = (p) => /^(#[\w-]+\s*)+$/.test(p.trim());

// House rule: no comment-bait. A post ends on its own statement, not on a question
// to the reader. Removes question sentences from the end of the last paragraph of
// prose (hashtags are kept where they were).
export function dropClosingQuestion(text) {
  const paras = String(text || "").split(/\n{2,}/);
  const tail = [];
  while (paras.length && isHashtagLine(paras[paras.length - 1])) tail.unshift(paras.pop());
  while (paras.length) {
    const last = paras[paras.length - 1].trim();
    const sentences = last.match(/[^.!?]+[.!?]+["”’)]*\s*|[^.!?]+$/g) || [last];
    while (sentences.length && /\?["”’)]*\s*$/.test(sentences[sentences.length - 1])) sentences.pop();
    const kept = sentences.join("").trim();
    if (kept === last) break;
    if (kept) { paras[paras.length - 1] = kept; break; }
    paras.pop();
  }
  return [...paras, ...tail].join("\n\n").trim();
}

export function hostOf(url) {
  try {
    return new URL(url).hostname.replace(/^www\./, "").toLowerCase();
  } catch {
    return "";
  }
}

export function distinctHosts(urls) {
  return [...new Set((urls || []).map(hostOf).filter(Boolean))];
}
