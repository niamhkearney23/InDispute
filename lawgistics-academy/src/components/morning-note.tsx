import { sentTime, type MorningNote } from '@/lib/notes/rules';

/**
 * The supervisor's few lines on Today (0050), in their own words and under
 * their own name. Set as marginalia beside the day's work: a rule, the note in
 * the editorial serif, and who wrote it in the mono face.
 */
export function MorningNoteCard({ note, timezone }: { note: MorningNote; timezone: string }) {
  const name = note.authorName ?? 'Your supervisor';
  return (
    <section aria-label="A note from your supervisor" className="border-t border-ink pt-4">
      <p className="eyebrow">A note from your supervisor</p>
      <blockquote className="mt-3 font-serif text-[1.375rem] leading-[1.3] whitespace-pre-line text-ink">
        {note.body}
      </blockquote>
      <p className="mt-4 font-mono text-xs text-muted">
        {name} · {sentTime(note.createdAt, timezone)}
      </p>
    </section>
  );
}
