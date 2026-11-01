import { useEffect, useRef, useState } from 'react';
import type { ChangeEvent, DragEvent } from 'react';
import {
  Archive, ArrowDownToLine, BatteryMedium, Check, ChevronDown, Clipboard,
  Cloud, Code2, Copy, Cpu, File, FileImage, FileText, FolderInput, Image, Link2,
  MemoryStick, Music2, Pause, Play, Plus, ScanText, Search, ShieldCheck, SkipBack,
  SkipForward, Sparkles, X, Zap,
} from 'lucide-react';
import { playDrop, playPop, playSuccess } from '../utils/sound';

type Mode = 'shelf' | 'clipboard' | 'droplets';
type FileKind = 'image' | 'code' | 'doc' | 'archive' | 'other';

interface ShelfFile {
  id: string;
  name: string;
  size: number;
  kind: FileKind;
  preview?: string;
}

interface Clip {
  id: number;
  type: 'text' | 'link' | 'screenshot' | 'color';
  title: string;
  detail: string;
  time: string;
  extracted?: boolean;
}

const initialFiles: ShelfFile[] = [
  { id: 'sample-1', name: 'Brand-board.png', size: 2480000, kind: 'image' },
  { id: 'sample-2', name: 'Launch-notes.pdf', size: 840000, kind: 'doc' },
  { id: 'sample-3', name: 'Notch-motion.tsx', size: 18600, kind: 'code' },
];

const samples: ShelfFile[] = [
  { id: 'sample-4', name: 'Coastal-light.raw', size: 24800000, kind: 'image' },
  { id: 'sample-5', name: 'Research-archive.zip', size: 12600000, kind: 'archive' },
  { id: 'sample-6', name: 'Product-brief.pages', size: 430000, kind: 'doc' },
];

const initialClips: Clip[] = [
  { id: 1, type: 'screenshot', title: 'Screenshot — design notes', detail: '“Make space for the small things.”', time: 'Now' },
  { id: 2, type: 'link', title: 'getdroppy.app/guide', detail: 'https://getdroppy.app/guide', time: '2m' },
  { id: 3, type: 'color', title: 'Soft Lime', detail: '#C7F464', time: '8m' },
  { id: 4, type: 'text', title: 'A quieter way to work.', detail: 'Copied from Launch-notes.pdf', time: '12m' },
];

const tracks = [
  { title: 'Coastal Brake', artist: 'Tycho', duration: 224 },
  { title: 'Awake', artist: 'Tycho', duration: 283 },
  { title: 'A Walk', artist: 'Tycho', duration: 316 },
];

const formatBytes = (bytes: number) => {
  if (bytes < 1024 * 1024) return `${Math.max(1, Math.round(bytes / 1024))} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
};

const fileKind = (file: File): FileKind => {
  if (file.type.startsWith('image/')) return 'image';
  if (file.type.includes('zip') || file.type.includes('archive') || /\.(zip|rar|7z|tar|gz)$/i.test(file.name)) return 'archive';
  if (/\.(tsx?|jsx?|js|css|html|json|py|swift|rs|go|java)$/i.test(file.name)) return 'code';
  if (file.type.includes('pdf') || file.type.includes('document') || /\.(pdf|docx?|pages|txt|md|rtf)$/i.test(file.name)) return 'doc';
  return 'other';
};

function FileTypeIcon({ kind, size = 20 }: { kind: FileKind; size?: number }) {
  if (kind === 'image') return <FileImage size={size} />;
  if (kind === 'code') return <Code2 size={size} />;
  if (kind === 'doc') return <FileText size={size} />;
  if (kind === 'archive') return <Archive size={size} />;
  return <File size={size} />;
}

export default function InteractiveNotch() {
  const [expanded, setExpanded] = useState(false);
  const [pinned, setPinned] = useState(false);
  const [dragging, setDragging] = useState(false);
  const [mode, setMode] = useState<Mode>('shelf');
  const [files, setFiles] = useState<ShelfFile[]>(initialFiles);
  const [clips, setClips] = useState<Clip[]>(initialClips);
  const [query, setQuery] = useState('');
  const [status, setStatus] = useState('Drop files anywhere on the screen');
  const [sampleIndex, setSampleIndex] = useState(0);
  const [playing, setPlaying] = useState(true);
  const [trackIndex, setTrackIndex] = useState(0);
  const [progress, setProgress] = useState(38);
  const [cpu, setCpu] = useState(18);
  const [memory, setMemory] = useState(42);
  const fileInput = useRef<HTMLInputElement>(null);
  const filesRef = useRef(files);
  filesRef.current = files;

  useEffect(() => {
    if (!playing) return;
    const timer = window.setInterval(() => setProgress((value) => value >= 100 ? 0 : value + 0.25), 500);
    return () => window.clearInterval(timer);
  }, [playing]);

  useEffect(() => {
    const timer = window.setInterval(() => {
      setCpu((value) => Math.max(6, Math.min(76, value + Math.round((Math.random() - 0.5) * 12))));
      setMemory((value) => Math.max(32, Math.min(68, value + Math.round((Math.random() - 0.5) * 4))));
    }, 1800);
    return () => window.clearInterval(timer);
  }, []);

  useEffect(() => () => {
    filesRef.current.forEach((file) => { if (file.preview) URL.revokeObjectURL(file.preview); });
  }, []);

  const expand = () => {
    if (!expanded) playPop();
    setExpanded(true);
  };

  const addFiles = (incoming: File[]) => {
    if (!incoming.length) return;
    const next = incoming.map((file): ShelfFile => ({
      id: crypto.randomUUID(),
      name: file.name,
      size: file.size,
      kind: fileKind(file),
      preview: file.type.startsWith('image/') ? URL.createObjectURL(file) : undefined,
    }));
    setFiles((current) => [...next, ...current]);
    setMode('shelf');
    setPinned(true);
    setExpanded(true);
    setDragging(false);
    setStatus(`${incoming.length} ${incoming.length === 1 ? 'file' : 'files'} landed on your shelf`);
    playDrop();
  };

  const onDrop = (event: DragEvent<HTMLDivElement>) => {
    event.preventDefault();
    addFiles(Array.from(event.dataTransfer.files));
  };

  const onFileInput = (event: ChangeEvent<HTMLInputElement>) => {
    addFiles(Array.from(event.target.files ?? []));
    event.target.value = '';
  };

  const addSample = () => {
    const sample = samples[sampleIndex % samples.length];
    setSampleIndex((index) => index + 1);
    setFiles((current) => [{ ...sample, id: `${sample.id}-${Date.now()}` }, ...current]);
    setStatus(`${sample.name} added to your shelf`);
    playDrop();
  };

  const removeFile = (id: string) => {
    const removed = files.find((file) => file.id === id);
    if (removed?.preview) URL.revokeObjectURL(removed.preview);
    setFiles((current) => current.filter((file) => file.id !== id));
    playPop();
  };

  const runAction = (action: string) => {
    if (!files.length) {
      setStatus('Add a file to use quick actions');
      playPop();
      return;
    }
    const messages: Record<string, string> = {
      'Convert to WebP': 'Converted your image to WebP — 64% smaller',
      'Merge into PDF': 'Merged shelf documents into one PDF',
      'Compress to ZIP': 'Created Droppy-archive.zip',
      'Copy Cloud Link': 'Secure share link copied to your clipboard',
    };
    setStatus(messages[action]);
    if (action === 'Copy Cloud Link') {
      void navigator.clipboard?.writeText('https://droppy.local/share/7f3a9c').catch(() => undefined);
    }
    playSuccess();
  };

  const copyClip = (clip: Clip) => {
    void navigator.clipboard?.writeText(clip.detail).catch(() => undefined);
    setStatus(`Copied “${clip.title}”`);
    playSuccess();
  };

  const extractOcr = (id: number) => {
    setClips((current) => current.map((clip) => clip.id === id ? { ...clip, extracted: true } : clip));
    setStatus('Vision extracted 31 characters on-device');
    playSuccess();
  };

  const changeTrack = (direction: number) => {
    setTrackIndex((index) => (index + direction + tracks.length) % tracks.length);
    setProgress(0);
    playPop();
  };

  const filteredClips = clips.filter((clip) => `${clip.title} ${clip.detail}`.toLowerCase().includes(query.toLowerCase()));
  const track = tracks[trackIndex];

  return (
    <section id="simulator" className="relative py-24 sm:py-32">
      <div className="page-shell">
        <div className="mx-auto mb-12 max-w-3xl text-center sm:mb-16">
          <div className="eyebrow mb-5"><MousePointerLabel /> Interactive playground</div>
          <h2 className="section-title">Go ahead. Use the notch.</h2>
          <p className="section-copy mx-auto mt-5 max-w-xl">Hover to open. Drag a file from your computer. This is a tiny taste of a much faster workflow.</p>
        </div>

        <div className="relative mx-auto max-w-[1080px] px-1 pb-8 pt-2 sm:px-5">
          <div className="absolute inset-x-[12%] top-[20%] h-[50%] rounded-full bg-lavender/10 blur-[100px]" />
          <div
            className={`relative h-[590px] overflow-hidden rounded-[24px] border border-white/15 bg-[#101013] p-[7px] shadow-[0_60px_120px_rgba(0,0,0,0.6)] transition sm:h-[650px] sm:rounded-[32px] sm:p-[10px] ${dragging ? 'ring-2 ring-lime/70' : ''}`}
            onDragOver={(event) => { event.preventDefault(); setDragging(true); setExpanded(true); }}
            onDragLeave={(event) => { if (!event.currentTarget.contains(event.relatedTarget as Node)) setDragging(false); }}
            onDrop={onDrop}
          >
            <div className="soft-noise relative h-full overflow-hidden rounded-[18px] bg-[#17151f] sm:rounded-[24px]">
              <div className="absolute inset-0 bg-[radial-gradient(ellipse_at_25%_20%,#343047_0%,transparent_45%),radial-gradient(ellipse_at_80%_70%,#293d3c_0%,transparent_45%),linear-gradient(145deg,#121118,#17171c)]" />
              <div className="absolute -right-[8%] top-[20%] h-[380px] w-[380px] rounded-full border border-white/[0.04] bg-lime/[0.035] blur-[1px]" />
              <div className="absolute -left-[15%] bottom-[-25%] h-[430px] w-[430px] rounded-full bg-lavender/[0.08] blur-[50px]" />

              <div className="absolute inset-x-0 top-0 z-10 flex h-8 items-center justify-between px-5 text-[9px] font-medium text-white/60 sm:px-7 sm:text-[10px]">
                <div className="flex items-center gap-4"><span className="text-sm leading-none"></span><span className="text-white/85">Finder</span><span className="hidden sm:inline">File</span><span className="hidden sm:inline">Edit</span><span className="hidden sm:inline">View</span></div>
                <div className="flex items-center gap-2"><BatteryMedium size={14} /><span>100%</span><span>09:41</span></div>
              </div>

              <div className="absolute bottom-24 left-6 hidden grid-cols-2 gap-5 sm:grid">
                {['Notes', 'Screenshots', 'Designs', 'Archive'].map((name, index) => (
                  <div key={name} className="flex w-14 flex-col items-center gap-1.5 text-[9px] text-white/55">
                    <div className={`flex h-11 w-11 items-center justify-center rounded-xl border border-white/10 ${index === 1 ? 'bg-lavender/20' : 'bg-white/10'}`}><FolderInput size={21} className="text-white/65" /></div>
                    {name}
                  </div>
                ))}
              </div>

              <div className="absolute bottom-5 left-1/2 flex -translate-x-1/2 items-end gap-2 rounded-2xl border border-white/15 bg-white/10 p-2 shadow-2xl backdrop-blur-2xl sm:gap-3">
                {[FolderInput, Search, Image, Music2, Code2, Cloud].map((Icon, index) => (
                  <div key={index} className={`flex h-9 w-9 items-center justify-center rounded-[10px] shadow-lg sm:h-11 sm:w-11 ${index === 0 ? 'bg-[#5c9dff]' : index === 1 ? 'bg-[#33343a]' : index === 2 ? 'bg-[#a788ed]' : index === 3 ? 'bg-[#fa6375]' : index === 4 ? 'bg-[#343c47]' : 'bg-[#e6e7eb] text-[#4597dc]'}`}><Icon size={21} /></div>
                ))}
              </div>

              <div
                className={`spring-panel absolute left-1/2 top-3 z-30 -translate-x-1/2 overflow-hidden border border-white/[0.08] bg-black shadow-[0_25px_70px_rgba(0,0,0,0.55)] ${expanded ? 'rounded-[25px]' : 'cursor-pointer rounded-b-[16px] rounded-t-[8px]'}`}
                style={{ width: expanded ? 'min(720px, calc(100% - 24px))' : '190px', height: expanded ? '440px' : '31px' }}
                onMouseEnter={expand}
                onMouseLeave={() => { if (!pinned && !dragging) setExpanded(false); }}
                onClick={() => { if (!expanded) { setPinned(true); expand(); } }}
              >
                {!expanded && <div className="relative h-full w-full"><div className="absolute right-5 top-[10px] h-[9px] w-[9px] rounded-full bg-[#12282d] shadow-[inset_0_0_3px_#458397]" /><div className="absolute left-5 top-[12px] h-[6px] w-[6px] rounded-full bg-[#70d899] shadow-[0_0_6px_rgba(112,216,153,0.5)]" /></div>}

                {expanded && (
                  <div className="flex h-full min-w-[290px] flex-col text-left">
                    <div className="flex h-[58px] shrink-0 items-center justify-between border-b border-white/[0.07] px-4 sm:px-5">
                      <div className="flex items-center gap-2.5"><span className="flex h-6 w-6 items-center justify-center rounded-lg bg-lime text-black"><ArrowDownToLine size={13} /></span><span className="text-xs font-semibold">Droppy</span><span className="rounded-full bg-lime/10 px-2 py-0.5 text-[8px] font-semibold uppercase tracking-wider text-lime">Live</span></div>
                      <div className="flex items-center rounded-full bg-white/[0.055] p-1">
                        {(['shelf', 'clipboard', 'droplets'] as Mode[]).map((item) => (
                          <button key={item} onClick={() => { setMode(item); setPinned(true); playPop(); }} className={`rounded-full px-2.5 py-1.5 text-[10px] font-medium capitalize transition sm:px-3 ${mode === item ? 'bg-white/10 text-white shadow-sm' : 'text-white/40 hover:text-white/70'}`}>{item}</button>
                        ))}
                      </div>
                      <button className="icon-button !h-7 !w-7 !border-0 !bg-transparent" onClick={() => { setPinned(false); setExpanded(false); }} aria-label="Collapse notch"><ChevronDown size={15} /></button>
                    </div>

                    <div className="min-h-0 flex-1 p-3 sm:p-4">
                      {mode === 'shelf' && (
                        <div className="flex h-full flex-col">
                          <div className="mb-3 flex items-center justify-between gap-2">
                            <div><h3 className="text-sm font-semibold">Your shelf <span className="ml-1 text-[10px] font-normal text-white/30">{files.length} items</span></h3></div>
                            <div className="flex gap-1.5">
                              <button onClick={addSample} className="flex items-center gap-1 rounded-full bg-lime px-2.5 py-1.5 text-[9px] font-semibold text-black transition hover:bg-[#d7ff84] sm:px-3 sm:text-[10px]"><Plus size={12} /> Add sample file</button>
                              <button onClick={() => fileInput.current?.click()} className="icon-button !h-7 !w-7" title="Choose files" aria-label="Choose files from your computer"><FolderInput size={13} /></button>
                              <input ref={fileInput} type="file" multiple className="hidden" onChange={onFileInput} />
                            </div>
                          </div>

                          <div className={`grid min-h-0 flex-1 grid-cols-2 content-start gap-2 overflow-y-auto rounded-2xl border border-dashed p-2 transition sm:grid-cols-3 ${dragging ? 'border-lime bg-lime/[0.06]' : 'border-white/10 bg-white/[0.02]'}`}>
                            {files.map((file) => (
                              <div key={file.id} className="group relative min-w-0 overflow-hidden rounded-xl border border-white/[0.08] bg-[#17171b] p-2.5 transition hover:border-white/20">
                                <div className={`mb-2 flex h-[58px] items-center justify-center overflow-hidden rounded-lg ${file.kind === 'image' ? 'bg-gradient-to-br from-[#a99aca] to-[#556c78]' : file.kind === 'code' ? 'bg-[#222733] text-[#8eb7ff]' : file.kind === 'archive' ? 'bg-[#3b3324] text-[#eac378]' : 'bg-white/[0.06] text-white/55'}`}>
                                  {file.preview ? <img src={file.preview} alt="" className="h-full w-full object-cover" /> : file.kind === 'image' ? <div className="relative h-full w-full overflow-hidden"><div className="absolute -bottom-4 -left-2 h-14 w-24 rounded-full bg-[#d3b6ca]/70 blur-sm" /><div className="absolute bottom-0 right-0 h-10 w-16 rotate-12 bg-[#4f6470]" /><FileImage className="absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2 text-white/80" size={20} /></div> : <FileTypeIcon kind={file.kind} />}
                                </div>
                                <p className="truncate pr-4 text-[10px] font-medium text-white/85" title={file.name}>{file.name}</p>
                                <div className="mt-1 flex items-center justify-between"><span className="text-[8px] text-white/30">{formatBytes(file.size)}</span><span className="rounded bg-white/[0.06] px-1.5 py-0.5 text-[7px] uppercase text-white/40">{file.kind}</span></div>
                                <button onClick={() => removeFile(file.id)} className="absolute right-1.5 top-1.5 flex h-5 w-5 items-center justify-center rounded-full bg-black/65 text-white/60 opacity-0 backdrop-blur transition hover:bg-red-500 hover:text-white group-hover:opacity-100 focus:opacity-100" aria-label={`Remove ${file.name}`}><X size={11} /></button>
                              </div>
                            ))}
                            {!files.length && <button onClick={() => fileInput.current?.click()} className="col-span-full flex h-full min-h-[120px] flex-col items-center justify-center gap-2 text-white/35"><ArrowDownToLine size={24} /><span className="text-xs">Drop files here or click to browse</span></button>}
                          </div>

                          <div className="mt-3 grid grid-cols-4 gap-1.5">
                            {[
                              { label: 'Convert to WebP', short: 'WebP', icon: Image },
                              { label: 'Merge into PDF', short: 'Merge PDF', icon: FileText },
                              { label: 'Compress to ZIP', short: 'Zip', icon: Archive },
                              { label: 'Copy Cloud Link', short: 'Copy link', icon: Link2 },
                            ].map(({ label, short, icon: Icon }) => (
                              <button key={label} onClick={() => runAction(label)} title={label} className="flex min-w-0 items-center justify-center gap-1.5 rounded-lg border border-white/[0.07] bg-white/[0.04] px-1 py-2 text-[8px] text-white/55 transition hover:border-lime/20 hover:bg-lime/[0.06] hover:text-lime sm:text-[9px]"><Icon size={12} /><span className="truncate"><span className="hidden md:inline">{label}</span><span className="md:hidden">{short}</span></span></button>
                            ))}
                          </div>
                        </div>
                      )}

                      {mode === 'clipboard' && (
                        <div className="flex h-full flex-col">
                          <div className="mb-3 flex gap-2">
                            <label className="flex flex-1 items-center gap-2 rounded-xl border border-white/[0.07] bg-white/[0.04] px-3 py-2 focus-within:border-white/20"><Search size={13} className="text-white/30" /><input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search your clipboard…" className="w-full bg-transparent text-[11px] text-white outline-none placeholder:text-white/25" /></label>
                            <div className="hidden items-center gap-1.5 rounded-xl border border-lime/10 bg-lime/[0.05] px-3 text-[9px] text-lime/70 sm:flex" title="Sensitive clips from 1Password and Bitwarden are never saved"><ShieldCheck size={13} /> Password managers filtered</div>
                          </div>
                          <div className="min-h-0 flex-1 space-y-1.5 overflow-y-auto pr-1">
                            {filteredClips.map((clip) => (
                              <div key={clip.id} className="group flex items-center gap-3 rounded-xl border border-white/[0.055] bg-white/[0.025] p-2.5 transition hover:bg-white/[0.05]">
                                <div className={`flex h-11 w-11 shrink-0 items-center justify-center overflow-hidden rounded-lg ${clip.type === 'color' ? 'bg-lime text-black' : 'bg-white/[0.06] text-white/50'}`}>
                                  {clip.type === 'screenshot' ? <div className="h-full w-full bg-gradient-to-br from-[#5d536c] to-[#242d36] p-1.5"><div className="h-1 w-6 rounded bg-white/50" /><div className="mt-1 h-1 w-8 rounded bg-white/20" /><div className="mt-1 h-1 w-5 rounded bg-white/20" /></div> : clip.type === 'link' ? <Link2 size={17} /> : clip.type === 'color' ? <span className="text-[9px] font-bold">Aa</span> : <Clipboard size={17} />}
                                </div>
                                <div className="min-w-0 flex-1"><p className="truncate text-[10px] font-medium text-white/85">{clip.title}</p><p className={`mt-1 truncate text-[9px] ${clip.type === 'color' ? 'font-mono text-lime/70' : 'text-white/35'}`}>{clip.detail}</p></div>
                                <span className="text-[8px] text-white/25">{clip.time}</span>
                                {clip.type === 'screenshot' && <button onClick={() => extractOcr(clip.id)} className={`flex items-center gap-1 rounded-lg px-2 py-1.5 text-[9px] transition ${clip.extracted ? 'bg-lime/10 text-lime' : 'bg-white/[0.06] text-white/50 hover:text-white'}`}>{clip.extracted ? <Check size={11} /> : <ScanText size={11} />}<span className="hidden sm:inline">{clip.extracted ? 'OCR ready' : 'Extract OCR'}</span></button>}
                                <button onClick={() => copyClip(clip)} className="icon-button !h-7 !w-7 !border-0" aria-label={`Copy ${clip.title}`}><Copy size={12} /></button>
                              </div>
                            ))}
                            {!filteredClips.length && <div className="flex h-full items-center justify-center text-xs text-white/30">No clips match “{query}”</div>}
                          </div>
                        </div>
                      )}

                      {mode === 'droplets' && (
                        <div className="grid h-full grid-cols-1 gap-3 overflow-y-auto sm:grid-cols-[1.2fr_1fr]">
                          <div className="rounded-2xl border border-white/[0.07] bg-gradient-to-br from-white/[0.055] to-transparent p-4">
                            <div className="flex items-center justify-between"><span className="flex items-center gap-1.5 text-[9px] font-medium uppercase tracking-wider text-white/35"><Music2 size={12} /> Music droplet</span><span className="h-1.5 w-1.5 rounded-full bg-lime" /></div>
                            <div className="mt-5 flex items-center gap-4">
                              <div className="relative flex h-16 w-16 shrink-0 items-center justify-center overflow-hidden rounded-xl bg-gradient-to-b from-[#e9ba8c] via-[#b57679] to-[#35485c] shadow-lg"><div className="absolute bottom-2 h-5 w-24 -rotate-6 rounded-[50%] bg-[#263c4a]" /><div className="absolute bottom-0 h-3 w-20 rounded-[50%] bg-[#152a35]" /></div>
                              <div className="min-w-0"><p className="truncate text-sm font-semibold">{track.title}</p><p className="mt-1 text-[10px] text-white/40">{track.artist}</p></div>
                            </div>
                            <div className="mt-5 flex h-10 items-center gap-[3px]">
                              {[38, 65, 45, 90, 58, 74, 35, 86, 50, 70, 95, 46, 62, 80, 40, 72, 55, 90, 42, 65, 34, 75, 52, 82].map((height, index) => <span key={index} className={`visualizer-bar flex-1 rounded-full bg-gradient-to-t from-lime/30 to-lime ${playing ? '' : 'paused'}`} style={{ height: `${height}%`, animationDelay: `${index * -45}ms`, animationDuration: `${600 + (index % 5) * 100}ms` }} />)}
                            </div>
                            <div className="mt-4"><div className="h-1 rounded-full bg-white/10"><div className="h-full rounded-full bg-white/60 transition-all" style={{ width: `${progress}%` }} /></div><div className="mt-1.5 flex justify-between text-[8px] text-white/30"><span>1:{String(Math.floor(progress * 0.6)).padStart(2, '0')}</span><span>{Math.floor(track.duration / 60)}:{String(track.duration % 60).padStart(2, '0')}</span></div></div>
                            <div className="mt-2 flex items-center justify-center gap-5"><button onClick={() => changeTrack(-1)} className="text-white/45 hover:text-white" aria-label="Previous track"><SkipBack size={16} fill="currentColor" /></button><button onClick={() => { setPlaying((value) => !value); playPop(); }} className="flex h-9 w-9 items-center justify-center rounded-full bg-white text-black transition hover:scale-105" aria-label={playing ? 'Pause' : 'Play'}>{playing ? <Pause size={15} fill="currentColor" /> : <Play size={15} fill="currentColor" />}</button><button onClick={() => changeTrack(1)} className="text-white/45 hover:text-white" aria-label="Next track"><SkipForward size={16} fill="currentColor" /></button></div>
                          </div>
                          <div className="rounded-2xl border border-white/[0.07] bg-white/[0.025] p-4">
                            <div className="flex items-center justify-between"><span className="flex items-center gap-1.5 text-[9px] font-medium uppercase tracking-wider text-white/35"><Cpu size={12} /> System activity</span><span className="text-[8px] text-white/25">Live</span></div>
                            <div className="mt-5 space-y-5">
                              <div><div className="mb-2 flex justify-between text-[10px]"><span className="flex items-center gap-1.5 text-white/50"><Cpu size={12} /> CPU load</span><span className="font-mono text-white/80">{cpu}%</span></div><div className="h-1.5 rounded-full bg-white/[0.07]"><div className="h-full rounded-full bg-lavender transition-all duration-1000" style={{ width: `${cpu}%` }} /></div></div>
                              <div><div className="mb-2 flex justify-between text-[10px]"><span className="flex items-center gap-1.5 text-white/50"><MemoryStick size={12} /> Unified memory</span><span className="font-mono text-white/80">{(memory * 0.24).toFixed(1)} / 24 GB</span></div><div className="h-1.5 rounded-full bg-white/[0.07]"><div className="h-full rounded-full bg-lime transition-all duration-1000" style={{ width: `${memory}%` }} /></div></div>
                              <div className="flex items-center justify-between rounded-xl bg-white/[0.035] p-3"><span className="flex items-center gap-2 text-[10px] text-white/50"><BatteryMedium size={15} /> Battery</span><div className="text-right"><p className="text-xs font-medium">84%</p><p className="mt-0.5 text-[8px] text-white/25">6h 24m left</p></div></div>
                            </div>
                          </div>
                        </div>
                      )}
                    </div>

                    <div className="flex h-8 shrink-0 items-center justify-between border-t border-white/[0.06] px-4 text-[8px] text-white/30 sm:px-5"><span className="flex min-w-0 items-center gap-1.5 truncate"><Zap size={9} className="shrink-0 text-lime/70" /><span className="truncate">{status}</span></span><span className="ml-2 hidden shrink-0 items-center gap-1 sm:flex"><ShieldCheck size={9} /> Stays on your Mac</span></div>
                  </div>
                )}
              </div>

              {dragging && <div className="pointer-events-none absolute inset-3 z-20 flex items-center justify-center rounded-[20px] border-2 border-dashed border-lime/50 bg-lime/[0.05] backdrop-blur-[2px]"><div className="mt-[450px] rounded-full bg-lime px-4 py-2 text-xs font-semibold text-black shadow-xl">Release to drop on your shelf</div></div>}
            </div>
          </div>
          <div className="mx-auto h-3 w-[28%] rounded-b-2xl bg-gradient-to-b from-[#3c3c42] to-[#161619]" />
          <div className="mx-auto h-2 w-[42%] rounded-b-[50%] bg-[#111114] shadow-[0_15px_20px_rgba(0,0,0,0.45)]" />
        </div>

        <div className="mt-9 flex flex-wrap items-center justify-center gap-x-6 gap-y-3 text-[11px] text-white/35">
          <span className="flex items-center gap-2"><span className="flex h-5 w-5 items-center justify-center rounded-full border border-white/10 text-[9px] text-white/60">1</span> Hover the notch</span>
          <span className="flex items-center gap-2"><span className="flex h-5 w-5 items-center justify-center rounded-full border border-white/10 text-[9px] text-white/60">2</span> Drag your own files</span>
          <span className="flex items-center gap-2"><span className="flex h-5 w-5 items-center justify-center rounded-full border border-white/10 text-[9px] text-white/60">3</span> Try a quick action</span>
        </div>
      </div>
    </section>
  );
}

function MousePointerLabel() {
  return <Sparkles size={12} className="text-lime" />;
}
