import type { Metadata, Viewport } from 'next';
import { connection } from 'next/server';
import { Geist, IBM_Plex_Mono, Instrument_Serif } from 'next/font/google';
import './globals.css';
import { brand } from '@/lib/brand';
import { OPEN_COUNTRIES } from '@/lib/countries';

// The Modern Law School (the owner's brief, December 2026): Instrument Serif
// for editorial headlines, Geist for the interface, IBM Plex Mono for module
// numbers, dates, metadata and references.
const display = Instrument_Serif({
  subsets: ['latin'],
  weight: '400',
  style: ['normal', 'italic'],
  variable: '--font-display',
  display: 'swap',
});

const body = Geist({
  subsets: ['latin'],
  variable: '--font-body',
  display: 'swap',
});

const code = IBM_Plex_Mono({
  subsets: ['latin'],
  weight: ['400', '500'],
  variable: '--font-code',
  display: 'swap',
});

export const metadata: Metadata = {
  title: {
    default: brand.fullName,
    template: `%s · ${brand.fullName}`,
  },
  description: OPEN_COUNTRIES.includes('AU')
    ? 'Adaptive litigation training for law students and junior lawyers: PLT students in Australia, pupils and interns in Malaysia. Train like a lawyer.'
    : 'Adaptive litigation training for law students, pupils and interns in Malaysia. Train like a lawyer.',
  appleWebApp: { capable: true, title: brand.name, statusBarStyle: 'default' },
  icons: { apple: '/pwa-icon/180' },
};

export const viewport: Viewport = {
  themeColor: '#f5f3ee',
  width: 'device-width',
  initialScale: 1,
  viewportFit: 'cover',
};

export default async function RootLayout({ children }: { children: React.ReactNode }) {
  // Every page carries a script nonce minted for its own request (see
  // src/middleware.ts), and a page built once ahead of time has no request to
  // take one from: its scripts would be refused. Waiting on the connection
  // here makes every page under this layout render per request, including the
  // few that read no cookies of their own, like the not-found page.
  await connection();
  return (
    <html lang="en-AU" className={`${display.variable} ${body.variable} ${code.variable}`}>
      <body
        // A firm's accent replaces the default everywhere it is used, rather
        // than in the one button somebody remembered: --color-accent for the
        // cream pages, --brand-accent for the academy's look, which reads it.
        // The value is hex-checked in lib/brand before it reaches a style
        // attribute.
        style={
          brand.accent
            ? ({ '--color-accent': brand.accent, '--brand-accent': brand.accent } as React.CSSProperties)
            : undefined
        }
      >
        {children}
      </body>
    </html>
  );
}
