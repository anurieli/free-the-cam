// The guest page: what someone opens from a link to be on a call with an OpenCam user.
//
// The guest sees and hears the host. While the host records, this page records the guest's own camera
// and mic here, at full quality, and sends the pieces to the host as they talk. Pieces wait on this
// device until the host has them, so a reload or a dropped call loses nothing.

import {
  ConnectionState,
  DisconnectReason,
  Room,
  RoomEvent,
  RpcError,
  Track,
  VideoPresets,
  isBrowserSupported,
  type RemoteParticipant,
  type RemoteTrack,
  type RemoteTrackPublication,
  type TrackPublication,
  type Participant,
} from 'livekit-client';
import {
  HOST_IDENTITY,
  MAX_CHUNK_BYTES,
  RPC,
  TOPIC,
  TOPIC_FULL,
  VERSION,
  chunkAttributes,
  chunkKey,
  inviteFragment,
  now,
  parseInvite,
  readToken,
  shortCode,
  takeAllowed,
  type GuestNote,
  type Hello,
  type HelloReply,
  type HostNote,
  type Invite,
  type InviteProblem,
  type RecordOrder,
  type StopOrder,
} from '../core/protocol.ts';
import { PieceRecorder, pickMime, videoBitrate } from '../core/recorder.ts';
import { openStore, type Store, type Stored } from '../core/store.ts';
import { Uploader, type Progress } from '../core/uploader.ts';

// ---------------------------------------------------------------- Page helpers

const $ = <T extends HTMLElement = HTMLElement>(id: string): T => document.getElementById(id) as T;

/** With `?debug` in the address, the page says what it does in the browser's console. */
const debugging = new URLSearchParams(location.search).has('debug');
function log(...what: unknown[]): void {
  if (debugging) console.log('[opencam]', ...what);
}

type Screen = 'lobby' | 'call' | 'message';
function show(screen: Screen): void {
  for (const s of ['lobby', 'call', 'message'] as Screen[]) $(s).hidden = s !== screen;
  document.body.classList.toggle('in-call', screen === 'call');
}

function size(bytes: number): string {
  if (bytes < 1e6) return `${Math.max(1, Math.round(bytes / 1e3))} KB`;
  if (bytes < 1e9) return `${(bytes / 1e6).toFixed(bytes < 1e7 ? 1 : 0)} MB`;
  return `${(bytes / 1e9).toFixed(1)} GB`;
}

function remember(key: string, value?: string): string | null {
  try {
    if (value !== undefined) localStorage.setItem(key, value);
    return localStorage.getItem(key);
  } catch {
    return null;
  }
}

function tell(title: string, text: string, action?: { label: string; run: () => void }): void {
  $('message-title').textContent = title;
  $('message-text').textContent = text;
  const button = $<HTMLButtonElement>('message-action');
  button.hidden = !action;
  if (action) {
    button.textContent = action.label;
    button.onclick = action.run;
  }
  show('message');
  updateSending();
}

// ---------------------------------------------------------------- State

const page = {
  invite: null as Invite | null,
  host: 'The host',
  room: null as Room | null,
  roomName: '',
  identity: '',
  store: null as Store | null,
  uploader: null as Uploader | null,
  mime: pickMime(),
  camera: null as MediaStreamTrack | null,
  mic: null as MediaStreamTrack | null,
  recording: null as null | {
    order: RecordOrder;
    segment: number;
    recorder: PieceRecorder;
    at: number;
    mime: string;
    chunks: number;
    bytes: number;
  },
  /** The host ended the call. */
  ended: false,
  /** The guest left. */
  left: false,
  /** Joined at least once; the next joins are rejoins. */
  joined: false,
  progress: { chunks: 0, bytes: 0, sent: 0 } as Progress,
  wakeLock: null as { release(): Promise<void> } | null,
  meter: null as null | { context: AudioContext; frame: number },
};

// For tests: what the page is doing, read only.
Object.defineProperty(window, '__guest', {
  value: {
    get state() {
      return {
        joined: page.joined,
        connected: page.room?.state === ConnectionState.Connected,
        recording: page.recording ? { ...page.recording.order, segment: page.recording.segment } : null,
        progress: page.progress,
        ended: page.ended,
        left: page.left,
        mime: page.mime,
      };
    },
  },
});

// ---------------------------------------------------------------- Start

const problems: Record<InviteProblem, [string, string]> = {
  missing: ['This link is not complete', 'Part of the link is missing. Ask for it again, and open all of it.'],
  version: ['This link is newer than this page', 'Reload the page. If you still see this, ask for a new link.'],
  server: ['This link does not look right', 'Ask for a new link.'],
  token: ['This link does not look right', 'Part of the link is missing. Ask for it again, and open all of it.'],
  expired: ['This link has expired', 'Ask for a new one.'],
  setup: ["This call link isn't set up yet", 'Let the host know: the site still needs its call settings.'],
  offline: ["Couldn't open this link", 'Check your connection, then try again.'],
};

/** A long link carries everything after `#`. A short one, `/j/<code>`, is checked by the site, which answers the same. */
async function readInvite(): Promise<Invite | { problem: InviteProblem }> {
  const code = shortCode(location.pathname);
  if (!code) return parseInvite(location.hash);
  let reply: { url?: unknown; token?: unknown; host?: unknown; problem?: unknown };
  try {
    const response = await fetch(`/api/join?c=${encodeURIComponent(code)}`, { cache: 'no-store', credentials: 'omit' });
    reply = await response.json();
  } catch {
    return { problem: 'offline' };
  }
  if (typeof reply?.url === 'string' && typeof reply.token === 'string') {
    return parseInvite('#' + inviteFragment({ url: reply.url, token: reply.token, host: typeof reply.host === 'string' ? reply.host : '' }));
  }
  return { problem: reply?.problem === 'expired' ? 'expired' : reply?.problem === 'setup' ? 'setup' : 'token' };
}

async function start(): Promise<void> {
  const invite = await readInvite();
  if ('problem' in invite) {
    const [title, text] = problems[invite.problem];
    tell(title, text, invite.problem === 'offline' ? { label: 'Try again', run: () => location.reload() } : undefined);
    return;
  }
  page.invite = invite;
  page.host = invite.host || 'The host';
  const claims = readToken(invite.token)!;
  page.roomName = claims.room;
  page.identity = claims.identity;

  if (!isBrowserSupported() || !navigator.mediaDevices?.getUserMedia) {
    tell("This browser can't join calls", 'Open the link in Chrome or Safari.');
    return;
  }

  page.store = await openStore();
  page.uploader = new Uploader(page.store, page.roomName, { send: sendPiece }, onProgress, () => {
    banner('This browser is out of space. Keep this page open until everything is sent.');
  });
  await page.uploader.load();

  document.title = invite.host ? `Call with ${invite.host}` : 'Join the call';
  $('lobby-title').textContent = invite.host ? `Join ${invite.host}'s call` : 'Join the call';
  $('lobby-lead').textContent = page.mime
    ? `${page.host} records this call with OpenCam. Your camera and mic are recorded on this device at full quality and sent to ${invite.host || 'the host'} while you talk.`
    : `${page.host} records this call with OpenCam. This browser can join, but it can't make the full quality copy of you. Chrome or Safari can.`;
  $<HTMLInputElement>('name').value = remember('oc.name') ?? '';
  $<HTMLInputElement>('headphones').checked = remember('oc.headphones') === '1';
  lobbyNote();

  wireLobby();
  wireCall();
  window.addEventListener('beforeunload', (event) => {
    if (page.recording || (page.progress.chunks > 0 && !page.left)) {
      event.preventDefault();
      event.returnValue = '';
    }
  });

  show('lobby');
  await preview();
}

function lobbyNote(): void {
  const { bytes } = page.progress;
  $('lobby-note').textContent = bytes > 0
    ? `${size(bytes)} of your recording from before is still on this device. It is sent when you join.`
    : 'Nothing to install. Keep this page open until the call is over.';
}

// ---------------------------------------------------------------- Lobby

async function preview(): Promise<void> {
  stopMeter();
  for (const track of [page.camera, page.mic]) track?.stop();
  page.camera = page.mic = null;
  $('lobby-problem').hidden = true;
  const cameraId = $<HTMLSelectElement>('camera').value || remember('oc.camera') || undefined;
  const micId = $<HTMLSelectElement>('mic').value || remember('oc.mic') || undefined;
  const headphones = $<HTMLInputElement>('headphones').checked;
  const video: MediaTrackConstraints = {
    width: { ideal: 1920 },
    height: { ideal: 1080 },
    frameRate: { ideal: 30 },
    ...(cameraId ? { deviceId: { ideal: cameraId } } : {}),
  };
  const audio: MediaTrackConstraints = {
    echoCancellation: !headphones,
    noiseSuppression: !headphones,
    autoGainControl: false,
    channelCount: { ideal: 1 },
    sampleRate: { ideal: 48000 },
    ...(micId ? { deviceId: { ideal: micId } } : {}),
  };
  let stream: MediaStream | null = null;
  try {
    stream = await navigator.mediaDevices.getUserMedia({ video, audio });
  } catch (error) {
    const name = (error as DOMException)?.name;
    if (name === 'NotFoundError' || name === 'OverconstrainedError' || name === 'NotReadableError') {
      // No camera, or it is busy: a voice alone is still a guest.
      stream = await navigator.mediaDevices.getUserMedia({ audio }).catch(() => null);
    }
    if (!stream) {
      lobbyProblem(name === 'NotAllowedError' || name === 'SecurityError'
        ? 'Your browser is blocking the camera and mic for this page. Allow them in the address bar, then try again.'
        : 'No camera or mic could be opened. Check that one is plugged in and not used by another app, then try again.');
      $<HTMLButtonElement>('join').disabled = true;
      return;
    }
  }
  page.camera = stream.getVideoTracks()[0] ?? null;
  page.mic = stream.getAudioTracks()[0] ?? null;
  page.camera?.addEventListener('ended', () => onTrackEnded('camera'));
  page.mic?.addEventListener('ended', () => onTrackEnded('mic'));
  const video$ = $<HTMLVideoElement>('preview');
  video$.srcObject = page.camera ? new MediaStream([page.camera]) : null;
  $('preview-off').hidden = !!page.camera;
  await listDevices();
  startMeter();
  $<HTMLButtonElement>('join').disabled = !page.mic && !page.camera;
}

function lobbyProblem(text: string): void {
  $('lobby-problem-text').textContent = text;
  $('lobby-problem').hidden = false;
}

async function listDevices(): Promise<void> {
  const devices = await navigator.mediaDevices.enumerateDevices().catch(() => [] as MediaDeviceInfo[]);
  const fill = (id: string, kind: MediaDeviceKind, track: MediaStreamTrack | null) => {
    const select = $<HTMLSelectElement>(id);
    const current = track?.getSettings().deviceId ?? '';
    select.replaceChildren();
    let n = 0;
    for (const d of devices) {
      if (d.kind !== kind || !d.deviceId || d.deviceId === 'default' || d.deviceId === 'communications') continue;
      const option = document.createElement('option');
      option.value = d.deviceId;
      option.textContent = d.label || `${kind === 'videoinput' ? 'Camera' : 'Mic'} ${++n}`;
      option.selected = d.deviceId === current;
      select.append(option);
    }
    if (!select.options.length) {
      const option = document.createElement('option');
      option.textContent = kind === 'videoinput' ? 'No camera' : 'No mic';
      option.value = '';
      select.append(option);
    }
    select.disabled = select.options.length < 2;
  };
  fill('camera', 'videoinput', page.camera);
  fill('mic', 'audioinput', page.mic);
}

function startMeter(): void {
  if (!page.mic || typeof AudioContext === 'undefined') return;
  try {
    const context = new AudioContext();
    const source = context.createMediaStreamSource(new MediaStream([page.mic]));
    const analyser = context.createAnalyser();
    analyser.fftSize = 1024;
    source.connect(analyser);
    const samples = new Float32Array(analyser.fftSize);
    const level = $('level');
    const tick = () => {
      analyser.getFloatTimeDomainData(samples);
      let peak = 0;
      for (const s of samples) peak = Math.max(peak, Math.abs(s));
      const db = 20 * Math.log10(Math.max(peak, 1e-5));
      level.style.setProperty('width', `${Math.round(Math.min(1, Math.max(0, (db + 60) / 60)) * 100)}%`);
      if (page.meter) page.meter.frame = requestAnimationFrame(tick);
    };
    page.meter = { context, frame: requestAnimationFrame(tick) };
  } catch {
    page.meter = null;
  }
}

function stopMeter(): void {
  if (!page.meter) return;
  cancelAnimationFrame(page.meter.frame);
  void page.meter.context.close().catch(() => undefined);
  page.meter = null;
}

function wireLobby(): void {
  $<HTMLSelectElement>('camera').onchange = (e) => {
    remember('oc.camera', (e.target as HTMLSelectElement).value);
    void preview();
  };
  $<HTMLSelectElement>('mic').onchange = (e) => {
    remember('oc.mic', (e.target as HTMLSelectElement).value);
    void preview();
  };
  $<HTMLInputElement>('headphones').onchange = (e) => {
    remember('oc.headphones', (e.target as HTMLInputElement).checked ? '1' : '0');
    void preview();
  };
  $('retry').onclick = () => void preview();
  $<HTMLInputElement>('name').onkeydown = (e) => {
    if (e.key === 'Enter' && !$<HTMLButtonElement>('join').disabled) void join();
  };
  $('join').onclick = () => void join();
}

// ---------------------------------------------------------------- Joining

function guestName(): string {
  const name = $<HTMLInputElement>('name').value.trim().slice(0, 40);
  if (name) remember('oc.name', name);
  return name || 'Guest';
}

async function join(): Promise<void> {
  const invite = page.invite!;
  $<HTMLButtonElement>('join').disabled = true;
  $('join').textContent = 'Joining';
  stopMeter();
  page.left = false;
  const room = makeRoom();
  page.room = room;
  // Sound needs a click to start in most browsers, and this is one.
  void room.startAudio().catch(() => undefined);
  try {
    await room.connect(invite.url, invite.token);
  } catch (error) {
    page.room = null;
    $('join').textContent = 'Join call';
    $<HTMLButtonElement>('join').disabled = false;
    lobbyProblem(connectProblem(error));
    show('lobby');
    return;
  }
  page.joined = true;
  await publish(room);
  const name = guestName();
  await room.localParticipant.setName(name).catch(() => undefined);
  enterCall();
  if (room.remoteParticipants.has(HOST_IDENTITY)) void hostArrived();
  else hostAway(false);
  void keepAwake();
}

function connectProblem(error: unknown): string {
  const text = String((error as Error)?.message ?? error);
  if (/401|unauthorized|token/i.test(text)) return 'The call server did not accept this link. It may have expired. Ask for a new one.';
  return "Couldn't reach the call server. Check your internet connection, then try again.";
}

function makeRoom(): Room {
  const room = new Room({
    adaptiveStream: true,
    dynacast: true,
    publishDefaults: {
      simulcast: true,
      videoEncoding: { maxBitrate: 1_700_000, maxFramerate: 30 },
      videoSimulcastLayers: [VideoPresets.h180, VideoPresets.h360],
      red: true,
      dtx: false,
    },
  });

  room.registerRpcMethod(RPC.time, async (data) => {
    if (data.callerIdentity !== HOST_IDENTITY) throw new RpcError(1, 'Only the host asks.');
    return String(now());
  });
  room.registerRpcMethod(RPC.record, async (data) => {
    if (data.callerIdentity !== HOST_IDENTITY) throw new RpcError(1, 'Only the host asks.');
    const order = JSON.parse(data.payload) as RecordOrder;
    if (!takeAllowed(order.take) || !Number.isInteger(order.part) || order.part < 0) throw new RpcError(2, 'Not a part.');
    const segment = await startRecording(order);
    return JSON.stringify({ segment });
  });
  room.registerRpcMethod(RPC.stop, async (data) => {
    if (data.callerIdentity !== HOST_IDENTITY) throw new RpcError(1, 'Only the host asks.');
    const order = JSON.parse(data.payload) as StopOrder;
    await stopRecording(order);
    return '{}';
  });

  room.on(RoomEvent.DataReceived, (payload, participant, _kind, topic) => {
    if (topic !== TOPIC || participant?.identity !== HOST_IDENTITY) return;
    let note: HostNote;
    try {
      note = JSON.parse(new TextDecoder().decode(payload));
    } catch {
      return;
    }
    log('from host', note);
    if (note.t === 'ack' && Array.isArray(note.keys)) void page.uploader?.ack(note.keys.filter((k) => typeof k === 'string'));
    if (note.t === 'end') void callEnded();
  });
  room.on(RoomEvent.ParticipantConnected, (p) => {
    if (p.identity === HOST_IDENTITY) void hostArrived();
  });
  room.on(RoomEvent.ParticipantDisconnected, (p) => {
    if (p.identity === HOST_IDENTITY) hostAway(true);
  });
  room.on(RoomEvent.TrackSubscribed, onTrack);
  room.on(RoomEvent.TrackUnsubscribed, (track) => {
    track.detach().forEach((el) => el.id !== 'host-video' && el.remove());
    showHost();
  });
  room.on(RoomEvent.TrackMuted, (_pub: TrackPublication, p: Participant) => p.identity === HOST_IDENTITY && showHost());
  room.on(RoomEvent.TrackUnmuted, (_pub: TrackPublication, p: Participant) => p.identity === HOST_IDENTITY && showHost());
  room.on(RoomEvent.ParticipantNameChanged, () => showHost());
  room.on(RoomEvent.AudioPlaybackStatusChanged, () => soundBanner());
  room.on(RoomEvent.Reconnecting, () => banner('Connection lost. Trying again.'));
  room.on(RoomEvent.Reconnected, () => {
    banner(null);
    if (room.remoteParticipants.has(HOST_IDENTITY)) void hostArrived();
  });
  room.on(RoomEvent.Disconnected, (reason) => void onDisconnected(room, reason));
  return room;
}

async function publish(room: Room): Promise<void> {
  // The camera goes out as it is. LiveKit sends smaller copies to whoever needs them; the full
  // size stays for the recording here.
  if (page.camera) {
    await room.localParticipant.publishTrack(page.camera, { source: Track.Source.Camera, name: 'camera' }).catch(() => undefined);
  }
  if (page.mic) {
    await room.localParticipant.publishTrack(page.mic, { source: Track.Source.Microphone, name: 'mic' }).catch(() => undefined);
  }
}

function onTrack(track: RemoteTrack, _pub: RemoteTrackPublication, participant: RemoteParticipant): void {
  if (track.kind === Track.Kind.Audio) {
    const audio = track.attach();
    audio.hidden = true;
    document.body.append(audio);
  } else if (track.kind === Track.Kind.Video && participant.identity === HOST_IDENTITY) {
    track.attach($<HTMLVideoElement>('host-video'));
  }
  showHost();
}

function hostParticipant(): RemoteParticipant | undefined {
  return page.room?.remoteParticipants.get(HOST_IDENTITY);
}

function showHost(): void {
  const host = hostParticipant();
  const name = host?.name || page.invite?.host || 'Host';
  const camera = host?.getTrackPublication(Track.Source.Camera);
  const seen = !!camera?.track && !camera.isMuted;
  $('host-placeholder').hidden = seen;
  $('host-initial').textContent = host ? name.slice(0, 1).toUpperCase() : '';
  $('host-wait').textContent = !host
    ? `Waiting for ${page.invite?.host || 'the host'} to join.`
    : camera?.isMuted ? `${name}'s camera is off.` : name;
}

async function hostArrived(): Promise<void> {
  showHost();
  page.uploader?.hostHere(true);
  const room = page.room;
  if (!room) return;
  const hello: Hello = {
    version: VERSION,
    name: guestName(),
    canRecord: !!page.mime,
    mime: page.mime,
    pending: { chunks: page.progress.chunks, bytes: page.progress.bytes },
  };
  for (let attempt = 0; attempt < 5; attempt++) {
    try {
      const answer = await room.localParticipant.performRpc({
        destinationIdentity: HOST_IDENTITY,
        method: RPC.hello,
        payload: JSON.stringify(hello),
      });
      const reply = JSON.parse(answer) as HelloReply;
      if (reply.ended) await callEnded();
      else if (reply.recording && !page.left) await startRecording(reply.recording);
      return;
    } catch {
      if (!room.remoteParticipants.has(HOST_IDENTITY) || page.room !== room) return;
      await new Promise((resolve) => setTimeout(resolve, 2000));
    }
  }
}

function hostAway(left: boolean): void {
  page.uploader?.hostHere(false);
  showHost();
  if (left && !page.ended) banner(`${page.host} left the call. Your recording waits here until they are back.`);
}

async function onDisconnected(room: Room, reason?: DisconnectReason): Promise<void> {
  if (page.room !== room) return;
  page.uploader?.hostHere(false);
  page.room = null;
  if (reason === DisconnectReason.CLIENT_INITIATED) return;
  if (reason === DisconnectReason.DUPLICATE_IDENTITY) {
    await stopRecording(null, 'Opened somewhere else.');
    tell('This call is open somewhere else', 'This link was opened in another tab or on another device. Use that one.');
    return;
  }
  if (reason === DisconnectReason.PARTICIPANT_REMOVED) {
    await stopRecording(null, 'Removed by the host.');
    tell('You were removed from the call', `${page.host} took you out of this call.`);
    return;
  }
  if (reason === DisconnectReason.ROOM_DELETED) {
    await callEnded();
    return;
  }
  if (page.left || page.ended) return;
  // Gone for another reason, most often the network. The recording goes on here; join again.
  banner('Connection lost. Joining again.');
  await rejoin();
}

async function rejoin(): Promise<void> {
  for (let attempt = 0; !page.left && !page.ended; attempt++) {
    await new Promise((resolve) => setTimeout(resolve, Math.min(15_000, 2000 * (attempt + 1))));
    if (page.left || page.ended || page.room) return;
    const room = makeRoom();
    page.room = room;
    try {
      await room.connect(page.invite!.url, page.invite!.token);
      await publish(room);
      await room.localParticipant.setName(guestName()).catch(() => undefined);
      banner(null);
      if (room.remoteParticipants.has(HOST_IDENTITY)) void hostArrived();
      else hostAway(false);
      return;
    } catch {
      page.room = null;
    }
  }
}

// ---------------------------------------------------------------- Recording

function nextSegment(take: string, part: number): number {
  const key = `oc.seg|${page.roomName}|${take}|${part}`;
  const last = Number(remember(key) ?? '-1');
  const next = Number.isInteger(last) ? last + 1 : 0;
  remember(key, String(next));
  return next;
}

async function startRecording(order: RecordOrder): Promise<number> {
  const current = page.recording;
  if (current && current.order.take === order.take && current.order.part === order.part) return current.segment;
  if (current) await stopRecording(null, 'A new part started.');
  if (!page.mime) {
    note({ t: 'failed', take: order.take, part: order.part, why: "This browser can't make MP4." });
    return -1;
  }
  const tracks = [page.camera, page.mic].filter((t): t is MediaStreamTrack => !!t && t.readyState === 'live');
  if (!tracks.length) {
    note({ t: 'failed', take: order.take, part: order.part, why: 'No camera or mic.' });
    return -1;
  }
  const settings = page.camera?.getSettings() ?? {};
  const width = settings.width ?? 0, height = settings.height ?? 0;
  const segment = nextSegment(order.take, order.part);
  const recording = {
    order: { take: order.take, part: order.part, videoKbps: order.videoKbps },
    segment,
    recorder: null as unknown as PieceRecorder,
    at: now(),
    mime: page.mime,
    chunks: 0,
    bytes: 0,
  };
  recording.recorder = new PieceRecorder(
    new MediaStream(tracks),
    { mime: page.mime, videoBitsPerSecond: videoBitrate(width, height, order.videoKbps) },
    {
      started(at, mime) {
        recording.at = at;
        recording.mime = mime.startsWith('video/mp4') ? mime : page.mime;
        note({ t: 'started', take: order.take, part: order.part, segment, at, mime: recording.mime, width, height });
      },
      piece(piece) {
        log('piece', segment, piece.seq, piece.data.size, piece.final ? 'final' : '');
        if (piece.data.size > MAX_CHUNK_BYTES) return;
        recording.chunks++;
        recording.bytes += piece.data.size;
        const item: Stored = {
          key: chunkKey({ take: order.take, part: order.part, segment, seq: piece.seq }),
          room: page.roomName,
          take: order.take,
          part: order.part,
          segment,
          seq: piece.seq,
          final: piece.final,
          mime: recording.mime,
          at: recording.at,
          size: piece.data.size,
          order: now(),
        };
        void page.uploader?.add(item, piece.data);
      },
      stopped(why) {
        note({ t: 'stopped', take: order.take, part: order.part, segment, at: now(), chunks: recording.chunks, bytes: recording.bytes, why });
        if (page.recording === recording) page.recording = null;
        showRecording();
      },
    },
  );
  page.recording = recording;
  try {
    recording.recorder.start();
  } catch (error) {
    page.recording = null;
    note({ t: 'failed', take: order.take, part: order.part, why: String((error as Error)?.message ?? error) });
    showRecording();
    return -1;
  }
  showRecording();
  return segment;
}

/** Stops the part being recorded. With an order, only if it is that part. */
async function stopRecording(order: StopOrder | null, why = ''): Promise<void> {
  const current = page.recording;
  if (!current) return;
  if (order && (current.order.take !== order.take || current.order.part !== order.part)) return;
  page.recording = null;
  void why;
  await current.recorder.stop();
  showRecording();
}

function onTrackEnded(kind: 'camera' | 'mic'): void {
  if (!page.joined) return;
  banner(kind === 'camera' ? 'Your camera stopped. Check that it is still plugged in.' : 'Your mic stopped. Check that it is still plugged in.');
}

// ---------------------------------------------------------------- Sending

async function sendPiece(item: Stored, data: Blob): Promise<void> {
  log('send', item.key, data.size);
  const room = page.room;
  if (!room || room.state !== ConnectionState.Connected || !room.remoteParticipants.has(HOST_IDENTITY)) {
    throw new Error('The host is not here.');
  }
  const bytes = new Uint8Array(await data.arrayBuffer());
  await room.localParticipant.sendBytes(bytes, {
    topic: TOPIC_FULL,
    destinationIdentities: [HOST_IDENTITY],
    attributes: chunkAttributes(item),
    name: item.key,
    mimeType: item.mime.split(';')[0],
    compress: false,
  });
}

let lastProgressNote = 0;
function onProgress(progress: Progress): void {
  log('progress', progress.chunks, progress.bytes, progress.sent);
  page.progress = progress;
  updateSending();
  const t = performance.now();
  if (t - lastProgressNote > 2000 || progress.chunks === 0) {
    lastProgressNote = t;
    note({ t: 'progress', chunks: progress.chunks, bytes: progress.bytes, sent: progress.sent });
  }
  if (progress.chunks === 0 && (page.ended || page.left) && page.room) void finish();
}

function updateSending(): void {
  const { chunks, bytes, sent } = page.progress;
  const pill = $('send');
  if (chunks > 0) {
    pill.hidden = false;
    $('send-text').textContent = `Sending ${size(bytes)}`;
  } else {
    pill.hidden = sent === 0;
    $('send-text').textContent = 'All sent';
  }
  const line = $('message-send');
  if (page.ended || page.left) {
    line.hidden = chunks === 0 && sent === 0;
    line.textContent = chunks > 0
      ? `Sending your recording to ${page.invite?.host || 'the host'}: ${size(bytes)} left. Keep this page open until it is done.`
      : 'Everything is sent. You can close this page.';
  }
}

function note(message: GuestNote): void {
  const room = page.room;
  if (!room || room.state !== ConnectionState.Connected || !room.remoteParticipants.has(HOST_IDENTITY)) return;
  const data = new TextEncoder().encode(JSON.stringify(message));
  void room.localParticipant.publishData(data, { reliable: true, topic: TOPIC, destinationIdentities: [HOST_IDENTITY] }).catch(() => undefined);
}

// ---------------------------------------------------------------- In the call

function enterCall(): void {
  show('call');
  const self = $<HTMLVideoElement>('self-video');
  self.srcObject = page.camera ? new MediaStream([page.camera]) : null;
  $('self-placeholder').hidden = !!page.camera;
  showHost();
  showRecording();
  soundBanner();
}

function showRecording(): void {
  const on = !!page.recording;
  $('rec').classList.toggle('on', on);
  $('rec-text').textContent = on ? 'Recording' : 'Not recording';
}

let bannerTimer: ReturnType<typeof setTimeout> | null = null;
function banner(text: string | null, action?: { label: string; run: () => void }): void {
  if (bannerTimer) clearTimeout(bannerTimer);
  $('banner').hidden = !text;
  $('banner-text').textContent = text ?? '';
  const button = $<HTMLButtonElement>('banner-action');
  button.hidden = !action;
  if (action) {
    button.textContent = action.label;
    button.onclick = action.run;
  } else if (text) {
    bannerTimer = setTimeout(() => ($('banner').hidden = true), 8000);
  }
}

function soundBanner(): void {
  const room = page.room;
  if (room && !room.canPlaybackAudio) {
    banner('Your browser paused the sound.', { label: 'Turn on sound', run: () => void room.startAudio().then(() => banner(null)) });
  }
}

function wireCall(): void {
  const micButton = $('mic-toggle'), camButton = $('cam-toggle');
  micButton.onclick = () => {
    const off = micButton.getAttribute('aria-pressed') !== 'true';
    if (page.mic) page.mic.enabled = !off;
    void setMuted(Track.Source.Microphone, off);
    micButton.setAttribute('aria-pressed', String(off));
    micButton.title = off ? 'Turn your mic on' : 'Mute your mic';
  };
  camButton.onclick = () => {
    const off = camButton.getAttribute('aria-pressed') !== 'true';
    if (page.camera) page.camera.enabled = !off;
    void setMuted(Track.Source.Camera, off);
    camButton.setAttribute('aria-pressed', String(off));
    camButton.title = off ? 'Turn your camera on' : 'Turn your camera off';
    $('self-placeholder').hidden = !off && !!page.camera;
  };
  let sure: ReturnType<typeof setTimeout> | null = null;
  $('leave').onclick = () => {
    const button = $('leave');
    if (page.recording && !sure) {
      button.textContent = 'Leave while recording?';
      button.classList.add('sure');
      sure = setTimeout(() => {
        sure = null;
        button.textContent = 'Leave';
        button.classList.remove('sure');
      }, 4000);
      return;
    }
    if (sure) clearTimeout(sure);
    sure = null;
    button.textContent = 'Leave';
    button.classList.remove('sure');
    void leave();
  };
}

async function setMuted(source: Track.Source, muted: boolean): Promise<void> {
  // A muted camera records black and a muted mic records silence, here and in the call.
  const pub = page.room?.localParticipant.getTrackPublication(source);
  if (!pub?.track) return;
  await (muted ? pub.track.mute() : pub.track.unmute()).catch(() => undefined);
}

/** Camera and mic off, and out of the call. What is left to send keeps going. */
async function hangUp(): Promise<void> {
  await stopRecording(null, 'Left the call.');
  const room = page.room;
  if (room) {
    for (const track of [page.camera, page.mic]) if (track) await room.localParticipant.unpublishTrack(track, false).catch(() => undefined);
  }
  for (const track of [page.camera, page.mic]) track?.stop();
  page.camera = page.mic = null;
  for (const el of document.querySelectorAll('audio')) el.remove();
  void page.wakeLock?.release().catch(() => undefined);
  page.wakeLock = null;
}

async function leave(): Promise<void> {
  page.left = true;
  await hangUp();
  page.uploader!.rate.unlimited = true;
  tell('You left the call', page.progress.chunks > 0 ? '' : 'Thanks for joining.', { label: 'Join again', run: () => location.reload() });
  if (page.progress.chunks === 0) await finish();
}

async function callEnded(): Promise<void> {
  if (page.ended) return;
  page.ended = true;
  await hangUp();
  page.uploader!.rate.unlimited = true;
  tell('The call has ended', `Thanks for joining ${page.invite?.host || 'the call'}.`);
  if (page.progress.chunks === 0) await finish();
}

/** Everything is sent: out of the call for good. */
async function finish(): Promise<void> {
  log('finish');
  const room = page.room;
  page.room = null;
  page.uploader?.stop();
  await room?.disconnect(false).catch(() => undefined);
  updateSending();
}

async function keepAwake(): Promise<void> {
  try {
    const lock = await (navigator as Navigator & { wakeLock?: { request(type: 'screen'): Promise<{ release(): Promise<void> }> } }).wakeLock?.request('screen');
    page.wakeLock = lock ?? null;
  } catch {
    page.wakeLock = null;
  }
}

// Quality of the connection sets the sending speed.
setInterval(() => {
  const room = page.room;
  if (room?.state === ConnectionState.Connected) page.uploader?.rate.quality(String(room.localParticipant.connectionQuality));
}, 5000);

void start();
