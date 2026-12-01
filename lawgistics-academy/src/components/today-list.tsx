import Link from '@/components/app-link';
import { cn } from '@/components/ui';
import { CheckIcon } from '@/components/icons';
import { doneCount, type TodayItem } from '@/lib/homework/today-list';

/** "Set for today": the day's homework as one checklist, each line a link. */
export function TodayList({
  items,
  startTraining,
  upNext,
}: {
  items: TodayItem[];
  /** The real start button for the training line, made by the page. */
  startTraining?: (label: string) => React.ReactNode;
  /**
   * The line the "Your next task" card above is about. It stays on the list,
   * which is the whole day's checklist, marked "Up next" and without a start
   * button of its own: the card carries it, so the page has one Start.
   */
  upNext?: string | null;
}) {
  const { done, of } = doneCount(items);
  // Counted lines (a box that ticks) and the rest (a video, the reading,
  // work to put your name on, a practice file): two groups, each saying
  // what it is, so "0 of 1 done" sits beside the one thing it counts.
  const required = items.filter((i) => i.done !== null);
  const extra = items.filter((i) => i.done === null);
  let n = 0;

  const row = (item: TodayItem) => {
    const number = item.done === null ? null : ++n;
    const isNext = Boolean(upNext) && item.key === upNext;
    const startable = Boolean(item.start && startTraining) && !isNext;
    const rowClass = cn(
      'pressable relative flex min-h-16 items-center gap-4 py-3.5 pr-1 pl-4 hover:bg-paper-sunk/50 active:bg-paper-sunk sm:pl-5',
      // The line to do first carries a chartreuse rule down its left edge.
      isNext && 'before:absolute before:inset-y-0 before:left-0 before:w-[3px] before:bg-chartreuse',
    );
    const inner = (
      <>
        <span
          aria-hidden
          className={cn(
            'flex w-7 shrink-0 items-center justify-start font-mono text-[0.8125rem] tabular-nums',
            item.done ? 'text-verdict-correct' : item.urgent ? 'text-ink' : 'text-muted',
          )}
        >
          {item.done ? (
            <CheckIcon className="size-4" />
          ) : number !== null ? (
            String(number).padStart(2, '0')
          ) : (
            '\u00b7'
          )}
        </span>
        <span className="min-w-0 flex-1">
          <span className={cn('block font-semibold', item.done && 'text-muted')}>
            {item.label}
            {item.done ? <span className="sr-only"> (done)</span> : null}
          </span>
          <span className={cn('block text-sm', item.urgent ? 'text-verdict-wrong' : 'text-muted')}>
            {item.meta}
          </span>
        </span>
        {isNext ? (
          <span className="shrink-0 font-mono text-[0.6875rem] tracking-[0.08em] text-periwinkle-ink uppercase">
            Up next
          </span>
        ) : startable ? (
          startTraining!(item.start!)
        ) : (
          <span aria-hidden className="text-muted">
            ›
          </span>
        )}
      </>
    );
    return (
      <li key={item.key}>
        {startable ? (
          <div className={rowClass}>{inner}</div>
        ) : (
          <Link href={isNext && item.start ? '#next-task' : item.href} className={rowClass}>
            {inner}
          </Link>
        )}
      </li>
    );
  };

  const group = 'divide-y divide-rule border-y border-rule';
  return (
    <section aria-labelledby="set-for-today" className="space-y-3">
      <h2 id="set-for-today" className="text-[1.75rem] leading-none sm:text-[2rem]">
        On your desk
      </h2>
      {items.length === 0 ? (
        // Said, not left blank: a new learner with nothing set yet should
        // know that is expected, and where it will come from.
        <p className="border-y border-rule py-4 text-sm text-slate">
          Nothing is set for today yet. When your supervisor sets work, or your training opens, it appears
          here.
        </p>
      ) : (
        <>
          {required.length > 0 ? (
            <div>
              <div className="mb-1.5 flex items-baseline justify-between gap-3">
                <h3 className="eyebrow">Required</h3>
                <p className="font-mono text-xs text-muted tabular-nums">
                  {done} of {of} done
                </p>
              </div>
              <ol className={group}>{required.map(row)}</ol>
            </div>
          ) : null}
          {extra.length > 0 ? (
            <div>
              <div className="mb-1.5 flex items-baseline justify-between gap-3">
                <h3 className="eyebrow">Also today</h3>
                <p className="font-mono text-xs text-muted">Not counted</p>
              </div>
              <ul className={group}>{extra.map(row)}</ul>
            </div>
          ) : null}
        </>
      )}
    </section>
  );
}
