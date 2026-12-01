import Link from '@/components/app-link';
import { Pill } from '@/components/ui';
import { Avatar } from '@/components/avatar';
import type { CoachSession } from '@/lib/lessons/sessions';
import { Materials } from '@/components/materials';
import type { WorkPost } from '@/lib/work/service';

/**
 * This morning's session, on the dashboard.
 *
 * The training runs 7am to 11am. Somebody opening the app at ten past seven
 * should see what their coach has put up for that morning before anything else,
 * because that is the thing with a time on it. The questions will still be there
 * at nine.
 *
 * Framed rather than linked out. Sending somebody to YouTube at seven in the
 * morning ends with them watching something else at ten past.
 *
 * The url is checked before this is called. Nothing here trusts it.
 */
export function SessionCard({
  session,
  more,
  materials = [],
}: {
  session: CoachSession;
  /** How many others are up, so the link says whether it is worth pressing. */
  more: number;
  /** What the coach hung under it: a reading, or a task that goes with it. */
  materials?: WorkPost[];
}) {
  return (
    <section className="border-t border-ink pt-4">
      <div className="mb-3 flex flex-wrap items-center gap-x-3 gap-y-1">
        <span className="eyebrow">This morning</span>
        {session.traineesOnly ? <Pill>Trainees only</Pill> : null}
        {session.publishedByName ? (
          <span className="flex items-center gap-1.5 text-xs text-muted">
            <Avatar
              url={session.publishedByAvatarUrl}
              cartoon={session.publishedByCartoon}
              name={session.publishedByName}
              size={18}
            />
            from {session.publishedByName}
          </span>
        ) : null}
      </div>

      <h2 className="text-[1.75rem] leading-tight sm:text-[2.125rem]">{session.title}</h2>
      {session.summary ? (
        <p className="mt-1.5 max-w-2xl text-sm text-slate">{session.summary}</p>
      ) : null}

      <div className="mt-5 aspect-video w-full overflow-hidden border border-rule bg-paper-sunk">
        <iframe
          src={session.url}
          title={session.title}
          allow="accelerometer; clipboard-write; encrypted-media; picture-in-picture"
          allowFullScreen
          loading="lazy"
          referrerPolicy="strict-origin-when-cross-origin"
          className="size-full"
        />
      </div>

      {/* A link somebody taps on a phone, so it is given a row to be tapped in.
          As bare text it was a 17px target, which is half what a thumb needs and
          is the sort of thing that reads as the app ignoring you. */}
      <Materials posts={materials} />

      {more > 0 ? (
        <p className="mt-2">
          <Link
            href="/sessions"
            className="-mx-1 inline-flex min-h-11 items-center rounded-[5px] px-1 text-sm text-accent underline underline-offset-2 hover:bg-paper-sunk"
          >
            {more} earlier session{more === 1 ? '' : 's'}
          </Link>
        </p>
      ) : null}
    </section>
  );
}
