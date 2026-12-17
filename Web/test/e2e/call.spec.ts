// A host page and a guest page in real Chrome, on a LiveKit server on this computer.
// The host page's bridge to OpenCam is played by the test: it keeps every message and answers each
// piece of the guest's recording at once, as OpenCam does once the piece is on its disk.

import { expect, test, type Browser, type BrowserContext, type Page } from '@playwright/test';
import { execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join as joinPath } from 'node:path';
import { makeCode } from '../../src/server/invite.ts';
import { token } from '../token.ts';

const SERVER = 'ws://127.0.0.1:7880';
const BASE = 'http://127.0.0.1:4173';

type Message = Record<string, any> & { type: string };

let counter = 0;
function roomName(): string {
  return `oc-test-${Date.now().toString(16)}-${counter++}`;
}

async function openHost(browser: Browser, room: string, options: { ack?: boolean } = {}): Promise<{ page: Page; context: BrowserContext }> {
  const context = await browser.newContext();
  const page = await context.newPage();
  await page.addInitScript((ack: boolean) => {
    const w = window as any;
    w.__toApp = [];
    w.webkit = {
      messageHandlers: {
        opencam: {
          postMessage(message: any) {
            w.__toApp.push(message);
            if (ack && message.type === 'full') setTimeout(() => w.opencam.receive({ type: 'ack', guest: message.guest, key: message.key }), 5);
          },
        },
      },
    };
  }, options.ack ?? true);
  await page.goto(`${BASE}/host/`);
  await page.waitForFunction(() => (window as any).__toApp.some((m: Message) => m.type === 'ready'));
  await toPage(page, {
    type: 'connect',
    url: SERVER,
    token: token({ identity: 'host', room, name: 'Ariel' }),
    camera: { kind: 'device', width: 1280, height: 720, fps: 30 },
    mic: {},
  });
  await expect.poll(() => lastState(page).then((s) => s?.room)).toBe('connected');
  return { page, context };
}

function guestLink(room: string, identity: string, options: { ttl?: number } = {}): string {
  const params = new URLSearchParams({ v: '1', u: SERVER, t: token({ identity, room, canUpdateOwnMetadata: true, ttl: options.ttl }), h: 'Ariel' });
  return `${BASE}/guest/#${params}`;
}

async function openGuest(browser: Browser, room: string, identity = 'guest-1'): Promise<{ page: Page; context: BrowserContext }> {
  const context = await browser.newContext();
  const page = await context.newPage();
  await page.goto(guestLink(room, identity));
  await join(page);
  return { page, context };
}

async function join(page: Page): Promise<void> {
  await expect(page.locator('#lobby')).toBeVisible();
  await page.fill('#name', 'Sam');
  await expect(page.locator('#join')).toBeEnabled();
  await page.click('#join');
  await expect(page.locator('#call')).toBeVisible();
}

function toPage(page: Page, message: Message): Promise<void> {
  return page.evaluate((m) => (window as any).opencam.receive(m), message);
}

function messages(page: Page, type: string): Promise<Message[]> {
  return page.evaluate((t) => (window as any).__toApp.filter((m: Message) => m.type === t), type);
}

async function lastState(page: Page): Promise<Message | undefined> {
  const states = await messages(page, 'state');
  return states[states.length - 1];
}

function guestState(page: Page): Promise<any> {
  return page.evaluate(() => (window as any).__guest.state);
}

/** Joins the pieces of one segment, in order, into a file. */
function joinPieces(pieces: Message[], name: string): { file: string; seqs: number[]; final: boolean } {
  const sorted = [...pieces].sort((a, b) => a.seq - b.seq);
  const seen = new Map<number, Message>();
  for (const p of sorted) seen.set(p.seq, p);
  const unique = [...seen.values()];
  const dir = mkdtempSync(joinPath(tmpdir(), 'oc-call-'));
  const file = joinPath(dir, name);
  writeFileSync(file, Buffer.concat(unique.map((p) => Buffer.from(p.data, 'base64'))));
  return { file, seqs: unique.map((p) => p.seq), final: unique.some((p) => p.final) };
}

function probe(file: string): { duration: number; video?: string; audio?: string; width?: number; height?: number } {
  const out = execFileSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration:stream=codec_type,codec_name,width,height', '-of', 'json', file], { encoding: 'utf8' });
  const json = JSON.parse(out);
  const video = json.streams.find((s: any) => s.codec_type === 'video');
  const audio = json.streams.find((s: any) => s.codec_type === 'audio');
  return { duration: Number(json.format.duration), video: video?.codec_name, audio: audio?.codec_name, width: video?.width, height: video?.height };
}

/** Every number from 0 to the last, once. */
function complete(seqs: number[]): boolean {
  return seqs.every((s, i) => s === i);
}

test('the guest and the host see each other', async ({ browser }) => {
  const room = roomName();
  const host = await openHost(browser, room);
  const guest = await openGuest(browser, room);

  await expect.poll(async () => (await lastState(host.page))?.guests?.[0]?.name).toBe('Sam');
  await expect.poll(async () => (await lastState(host.page))?.guests?.[0]?.camera).toBe(true);
  await expect.poll(async () => (await lastState(host.page))?.guests?.[0]?.canRecord).toBe(true);
  await expect.poll(() => host.page.evaluate(() => document.querySelector<HTMLVideoElement>('.tile video')?.videoWidth ?? 0)).toBeGreaterThan(0);
  await expect.poll(() => guest.page.evaluate(() => document.querySelector<HTMLVideoElement>('#host-video')!.videoWidth)).toBeGreaterThan(0);
  await expect(guest.page.locator('#host-placeholder')).toBeHidden();

  // The guest's clock is measured, and on one computer it agrees with the host's.
  await expect.poll(async () => (await messages(host.page, 'clock')).length).toBeGreaterThan(0);
  const clock = (await messages(host.page, 'clock')).pop()!;
  expect(Math.abs(clock.offset)).toBeLessThan(50);

  await guest.context.close();
  await host.context.close();
});

test('a recorded part arrives at full quality and as a spare copy', async ({ browser }) => {
  const room = roomName();
  const host = await openHost(browser, room);
  const guest = await openGuest(browser, room);
  await expect.poll(async () => (await lastState(host.page))?.guests?.[0]?.canRecord).toBe(true);

  const asked = await host.page.evaluate(() => performance.timeOrigin + performance.now());
  await toPage(host.page, { type: 'record', take: 'REC_1', part: 0 });
  await expect(guest.page.locator('#rec')).toHaveClass(/on/);
  await host.page.waitForTimeout(6000);
  await toPage(host.page, { type: 'stop', take: 'REC_1', part: 0 });
  await expect(guest.page.locator('#rec')).not.toHaveClass(/on/);

  await expect.poll(async () => (await messages(host.page, 'full')).some((m) => m.final), { timeout: 30_000 }).toBe(true);
  await expect.poll(async () => (await messages(host.page, 'backup')).some((m) => m.final), { timeout: 30_000 }).toBe(true);
  await expect.poll(async () => (await guestState(guest.page)).progress.chunks).toBe(0);
  await expect(guest.page.locator('#send-text')).toHaveText('All sent');

  const [started] = await messages(host.page, 'guestRecording');
  expect(started).toMatchObject({ guest: 'guest-1', take: 'REC_1', part: 0, segment: 0 });
  expect(started.at - asked).toBeGreaterThan(-50);
  expect(started.at - asked).toBeLessThan(2000);
  expect(started.error).toBeLessThan(50);

  const full = joinPieces(await messages(host.page, 'full'), 'guest.mp4');
  expect(complete(full.seqs)).toBe(true);
  expect(full.final).toBe(true);
  const fullInfo = probe(full.file);
  expect(fullInfo.video).toBe('h264');
  expect(fullInfo.audio).toBeTruthy();
  expect(fullInfo.duration).toBeGreaterThan(4.5);
  expect(fullInfo.duration).toBeLessThan(7.5);

  const spare = joinPieces(await messages(host.page, 'backup'), 'spare.mp4');
  expect(complete(spare.seqs)).toBe(true);
  const spareInfo = probe(spare.file);
  expect(spareInfo.video).toBe('h264');
  expect(spareInfo.audio).toBeTruthy();
  expect(spareInfo.duration).toBeGreaterThan(4.5);

  const stopped = await messages(host.page, 'guestStopped');
  expect(stopped[0]).toMatchObject({ take: 'REC_1', part: 0, segment: 0, chunks: full.seqs.length });

  await guest.context.close();
  await host.context.close();
});

test('a guest who reloads in the middle loses only a moment, and sends the rest', async ({ browser }) => {
  const room = roomName();
  const host = await openHost(browser, room);
  const guest = await openGuest(browser, room);
  await expect.poll(async () => (await lastState(host.page))?.guests?.[0]?.canRecord).toBe(true);

  await toPage(host.page, { type: 'record', take: 'REC_2', part: 3 });
  await expect(guest.page.locator('#rec')).toHaveClass(/on/);
  // Reload once a few pieces are made, however slow this computer is.
  const before = async () => (await messages(host.page, 'full')).filter((m) => m.segment === 0).length;
  await expect.poll(before, { timeout: 20_000 }).toBeGreaterThanOrEqual(2);
  await guest.page.waitForTimeout(1000);
  const sentBefore = await before();
  await guest.page.reload();
  await join(guest.page);
  // Back in, it starts recording again at once, in a new segment.
  await expect(guest.page.locator('#rec')).toHaveClass(/on/);
  await guest.page.waitForTimeout(4000);
  await toPage(host.page, { type: 'stop', take: 'REC_2', part: 3 });

  await expect
    .poll(async () => (await messages(host.page, 'full')).some((m) => m.segment === 1 && m.final), { timeout: 30_000 })
    .toBe(true);
  await expect.poll(async () => (await guestState(guest.page)).progress.chunks).toBe(0);

  const all = await messages(host.page, 'full');
  const first = joinPieces(all.filter((m) => m.segment === 0), 'first.mp4');
  const second = joinPieces(all.filter((m) => m.segment === 1), 'second.mp4');
  expect(first.seqs.length).toBeGreaterThanOrEqual(sentBefore);
  expect(complete(first.seqs)).toBe(true);
  expect(complete(second.seqs)).toBe(true);
  expect(second.final).toBe(true);
  // The first segment ends where the page went away, but what came is a file that plays.
  expect(probe(first.file).duration).toBeGreaterThan(2.5);
  expect(probe(second.file).duration).toBeGreaterThan(2.5);

  const starts = await messages(host.page, 'guestRecording');
  expect(starts.map((s) => s.segment)).toEqual([0, 1]);

  await guest.context.close();
  await host.context.close();
});

test('pieces wait while the host is away, and arrive once it is back', async ({ browser }) => {
  const room = roomName();
  const first = await openHost(browser, room);
  const guest = await openGuest(browser, room);
  await expect.poll(async () => (await lastState(first.page))?.guests?.[0]?.canRecord).toBe(true);

  await toPage(first.page, { type: 'record', take: 'REC_3', part: 0 });
  await expect(guest.page.locator('#rec')).toHaveClass(/on/);
  await first.page.waitForTimeout(3000);
  const before = await messages(first.page, 'full');
  await first.context.close();

  // The guest goes on recording, and keeps what it makes.
  await guest.page.waitForTimeout(5000);
  await expect.poll(async () => (await guestState(guest.page)).progress.chunks).toBeGreaterThan(0);

  // OpenCam's page comes back and says the part is still going, then stops it.
  const second = await openHost(browser, room);
  await toPage(second.page, { type: 'record', take: 'REC_3', part: 0 });
  await second.page.waitForTimeout(2000);
  await toPage(second.page, { type: 'stop', take: 'REC_3', part: 0 });
  await expect.poll(async () => (await messages(second.page, 'full')).some((m) => m.final), { timeout: 30_000 }).toBe(true);
  await expect.poll(async () => (await guestState(guest.page)).progress.chunks).toBe(0);

  const after = await messages(second.page, 'full');
  const all = joinPieces([...before, ...after], 'whole.mp4');
  expect(complete(all.seqs)).toBe(true);
  expect(all.final).toBe(true);
  // Still one segment: the guest never stopped.
  expect(new Set([...before, ...after].map((m) => m.segment))).toEqual(new Set([0]));
  expect(probe(all.file).duration).toBeGreaterThan(8);

  await guest.context.close();
  await second.context.close();
});

test('ending the call tells the guest, who finishes sending and is done', async ({ browser }) => {
  const room = roomName();
  const host = await openHost(browser, room);
  const guest = await openGuest(browser, room);
  await expect.poll(async () => (await lastState(host.page))?.guests?.[0]?.canRecord).toBe(true);
  await toPage(host.page, { type: 'record', take: 'REC_4', part: 1 });
  await expect(guest.page.locator('#rec')).toHaveClass(/on/);
  await host.page.waitForTimeout(3000);
  await toPage(host.page, { type: 'end' });

  await expect(guest.page.locator('#message-title')).toHaveText('The call has ended');
  await expect(guest.page.locator('#message-send')).toHaveText('Everything is sent. You can close this page.', { timeout: 30_000 });
  await expect.poll(async () => (await messages(host.page, 'full')).some((m) => m.final)).toBe(true);
  // The guest's camera and mic are off.
  expect(await guest.page.evaluate(() => (window as any).__guest.state.connected)).toBe(false);

  await guest.context.close();
  await host.context.close();
});

test('a link that is broken or expired says so', async ({ browser }) => {
  const context = await browser.newContext();
  const page = await context.newPage();
  await page.goto(`${BASE}/guest/#v=1&u=${encodeURIComponent(SERVER)}`);
  await expect(page.locator('#message-title')).toHaveText('This link is not complete');
  await page.goto(guestLink(roomName(), 'guest-x', { ttl: -60 }));
  await page.reload();
  await expect(page.locator('#message-title')).toHaveText('This link has expired');
  await page.goto(`${BASE}/guest/#v=1&u=${encodeURIComponent('http://example.com')}&t=a.b.c`);
  await page.reload();
  await expect(page.locator('#message-title')).toHaveText('This link does not look right');
  await context.close();
});

test('a guest joins from a short link and is recorded the same way', async ({ browser }) => {
  const room = 'oc-' + randomBytes(8).toString('hex');
  const guestId = 'guest-' + randomBytes(6).toString('base64url');
  const host = await openHost(browser, room);
  // Made the way OpenCam makes them, with the test server's secret.
  const code = makeCode({ room, guest: guestId, expires: Math.floor(Date.now() / 1000) + 3600, host: 'Ariel' }, 'secret');
  const context = await browser.newContext();
  const page = await context.newPage();
  await page.goto(`${BASE}/j/${code}`);
  await expect(page.locator('#lobby-title')).toHaveText("Join Ariel's call");
  await join(page);
  await expect.poll(async () => (await lastState(host.page))?.guests?.[0]?.identity).toBe(guestId);
  await expect.poll(async () => (await lastState(host.page))?.guests?.[0]?.canRecord).toBe(true);

  await toPage(host.page, { type: 'record', take: 'REC_5', part: 0 });
  await expect(page.locator('#rec')).toHaveClass(/on/);
  await host.page.waitForTimeout(4000);
  await toPage(host.page, { type: 'stop', take: 'REC_5', part: 0 });
  await expect.poll(async () => (await messages(host.page, 'full')).some((m) => m.final), { timeout: 30_000 }).toBe(true);
  const full = joinPieces(await messages(host.page, 'full'), 'short.mp4');
  expect(complete(full.seqs)).toBe(true);
  expect(probe(full.file).video).toBe('h264');
  expect((await messages(host.page, 'full')).every((m) => m.guest === guestId)).toBe(true);

  // A code that was changed, or has expired, says so.
  const changed = await context.newPage();
  await changed.goto(`${BASE}/j/${code.slice(0, 10)}${code[10] === 'A' ? 'B' : 'A'}${code.slice(11)}`);
  await expect(changed.locator('#message-title')).toHaveText('This link does not look right');
  const old = makeCode({ room, guest: guestId, expires: Math.floor(Date.now() / 1000) - 60, host: 'Ariel' }, 'secret');
  await changed.goto(`${BASE}/j/${old}`);
  await expect(changed.locator('#message-title')).toHaveText('This link has expired');

  await context.close();
  await host.context.close();
});
