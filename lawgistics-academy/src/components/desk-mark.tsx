/**
 * The masthead's drawing: a document seen as architecture. Clauses as rules
 * of different lengths against a margin line, one of them, the current one,
 * picked out in chartreuse. Abstract on purpose: no scales, no gavel, no
 * columns. Decorative, so hidden from screen readers.
 */
export function DeskMark({ className }: { className?: string }) {
  const lines = [
    [0, 132],
    [1, 104],
    [2, 120],
    [3, 64],
    [5, 140],
    [6, 92],
    [7, 116],
    [9, 128],
    [10, 72],
  ] as const;
  return (
    <svg aria-hidden viewBox="0 0 220 168" className={className} fill="none">
      <line x1="40" y1="4" x2="40" y2="164" stroke="var(--color-rule-strong)" strokeWidth="1" />
      <line x1="196" y1="4" x2="196" y2="164" stroke="var(--color-rule)" strokeWidth="1" />
      {lines.map(([row, w]) => (
        <line
          key={row}
          x1="52"
          y1={14 + row * 14}
          x2={52 + w}
          y2={14 + row * 14}
          stroke="var(--color-ink)"
          strokeOpacity={row === 5 ? 1 : 0.28}
          strokeWidth={row === 5 ? 1.5 : 1}
        />
      ))}
      <rect x="20" y={14 + 5 * 14 - 5} width="10" height="10" fill="var(--color-chartreuse)" />
      <text x="16" y="18" fontFamily="var(--font-code)" fontSize="8" fill="var(--color-muted)">
        01
      </text>
      <text x="16" y={18 + 9 * 14} fontFamily="var(--font-code)" fontSize="8" fill="var(--color-muted)">
        04
      </text>
    </svg>
  );
}
