import { useEffect, useState } from 'react';
import { Activity, ArrowUpRight, BatteryMedium, Bluetooth, Check, ChevronRight, Cpu, Headphones, Layers3, MemoryStick, Music2, Pause, Play, Plus, SkipBack, SkipForward, Volume2, Wifi } from 'lucide-react';
import { playPop } from '../utils/sound';

const tracks = [
  { title: 'Coastal Brake', artist: 'Tycho', album: 'Dive', color: 'from-[#e8b68b] via-[#a76c76] to-[#314455]' },
  { title: 'Montana', artist: 'Tycho', album: 'Awake', color: 'from-[#d7c6a0] via-[#788c89] to-[#33484d]' },
  { title: 'Horizon', artist: 'Tycho', album: 'Weather', color: 'from-[#e6c2b2] via-[#7b89a5] to-[#3c4f6a]' },
];

export default function DropletShowcase() {
  const [playing, setPlaying] = useState(true);
  const [trackIndex, setTrackIndex] = useState(0);
  const [elapsed, setElapsed] = useState(62);
  const [volume, setVolume] = useState(68);
  const [cpu, setCpu] = useState(14);
  const [memory, setMemory] = useState(9.8);
  const [activeTab, setActiveTab] = useState<'music' | 'system'>('music');
  const track = tracks[trackIndex];

  useEffect(() => {
    if (!playing) return;
    const timer = window.setInterval(() => setElapsed((value) => value >= 224 ? 0 : value + 1), 1000);
    return () => window.clearInterval(timer);
  }, [playing]);

  useEffect(() => {
    const timer = window.setInterval(() => {
      setCpu(Math.max(7, Math.min(48, 14 + Math.round(Math.random() * 18))));
      setMemory((value) => Math.max(8.9, Math.min(11.4, value + (Math.random() - 0.5) * 0.4)));
    }, 2200);
    return () => window.clearInterval(timer);
  }, []);

  const skip = (direction: number) => {
    setTrackIndex((index) => (index + direction + tracks.length) % tracks.length);
    setElapsed(0);
    playPop();
  };

  const time = (seconds: number) => `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;

  return (
    <section id="droplets" className="relative overflow-hidden py-24 sm:py-32">
      <div className="pointer-events-none absolute left-1/2 top-1/2 h-[600px] w-[900px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-lavender/[0.055] blur-[140px]" />
      <div className="page-shell relative">
        <div className="grid items-center gap-14 lg:grid-cols-[0.82fr_1.18fr] lg:gap-20">
          <div>
            <div className="eyebrow mb-5"><Layers3 size={12} className="text-lavender" /> Meet Droplets</div>
            <h2 className="section-title">Your notch.<br /><span className="text-white/30">Your little universe.</span></h2>
            <p className="section-copy mt-6 max-w-md">Droplets are tiny, focused apps that live exactly where you need them. Music, system stats, shortcuts—and room for whatever comes next.</p>
            <div className="mt-8 space-y-3">
              {['Instant controls without switching apps', 'Live system telemetry at a glance', 'A modular system that grows with you'].map((item) => <div key={item} className="flex items-center gap-3 text-sm text-white/55"><span className="flex h-5 w-5 items-center justify-center rounded-full bg-lime/10 text-lime"><Check size={11} /></span>{item}</div>)}
            </div>
            <button onClick={() => { setActiveTab(activeTab === 'music' ? 'system' : 'music'); playPop(); }} className="button-secondary group mt-9">Explore {activeTab === 'music' ? 'system activity' : 'music droplet'}<ArrowUpRight size={15} className="transition group-hover:translate-x-0.5 group-hover:-translate-y-0.5" /></button>
          </div>

          <div className="relative mx-auto w-full max-w-[650px]">
            <div className="absolute -inset-10 rounded-full bg-gradient-to-br from-lavender/[0.08] to-lime/[0.04] blur-[60px]" />
            <div className="relative rounded-[32px] border border-white/[0.1] bg-[#0c0c0f]/90 p-4 shadow-[0_50px_100px_rgba(0,0,0,0.5)] backdrop-blur-2xl sm:p-6">
              <div className="mb-5 flex items-center justify-between"><div className="flex items-center gap-2"><span className="flex h-7 w-7 items-center justify-center rounded-lg bg-white/[0.07]"><Layers3 size={14} className="text-lime" /></span><span className="text-xs font-semibold">Droplets</span><span className="rounded-full bg-white/[0.05] px-2 py-0.5 text-[8px] text-white/30">2 active</span></div><button onClick={() => { setActiveTab(activeTab === 'music' ? 'system' : 'music'); playPop(); }} className="icon-button !h-8 !w-8" aria-label="Switch droplet"><Plus size={15} /></button></div>
              <div className="mb-4 grid grid-cols-2 gap-2 rounded-xl bg-white/[0.025] p-1"><button onClick={() => { setActiveTab('music'); playPop(); }} className={`flex items-center justify-center gap-2 rounded-lg py-2 text-[10px] transition ${activeTab === 'music' ? 'bg-white/[0.08] text-white' : 'text-white/30'}`}><Music2 size={13} /> Music</button><button onClick={() => { setActiveTab('system'); playPop(); }} className={`flex items-center justify-center gap-2 rounded-lg py-2 text-[10px] transition ${activeTab === 'system' ? 'bg-white/[0.08] text-white' : 'text-white/30'}`}><Activity size={13} /> System</button></div>

              {activeTab === 'music' ? (
                <div className="rounded-[24px] border border-white/[0.07] bg-gradient-to-br from-white/[0.045] to-transparent p-5 sm:p-6">
                  <div className="flex items-center gap-5">
                    <div className={`relative flex h-24 w-24 shrink-0 overflow-hidden rounded-2xl bg-gradient-to-b ${track.color} shadow-[0_16px_35px_rgba(0,0,0,0.35)] sm:h-28 sm:w-28`}><div className="absolute left-[-20%] top-[38%] h-10 w-[150%] -rotate-6 rounded-[50%] bg-white/15 blur-[2px]" /><div className="absolute bottom-2 left-[-10%] h-8 w-[130%] -rotate-6 rounded-[50%] bg-[#253d48]/90" /><div className="absolute bottom-[-4px] left-[-10%] h-6 w-[130%] rotate-3 rounded-[50%] bg-[#142b35]" /></div>
                    <div className="min-w-0 flex-1"><div className="flex items-center gap-1.5 text-[8px] font-medium uppercase tracking-[0.18em] text-lime/60"><Headphones size={10} /> Now playing</div><h3 className="mt-2 truncate text-xl font-semibold tracking-[-0.035em] sm:text-2xl">{track.title}</h3><p className="mt-1 text-xs text-white/40">{track.artist} <span className="mx-1 text-white/15">•</span> {track.album}</p><div className="mt-4 flex items-center gap-2 text-[9px] text-white/30"><span className="h-1.5 w-1.5 rounded-full bg-lime" /> Lossless <span className="text-white/15">/</span> 24-bit</div></div>
                  </div>
                  <div className="mt-7 flex h-16 items-center gap-1">
                    {[22, 45, 72, 38, 88, 56, 32, 68, 95, 48, 78, 42, 62, 84, 36, 74, 55, 92, 45, 67, 30, 81, 58, 72, 40, 86, 52, 65, 34, 76, 46, 60].map((height, index) => <span key={index} className={`visualizer-bar flex-1 rounded-full ${index > 23 ? 'bg-white/10' : 'bg-gradient-to-t from-lavender/30 to-lavender'} ${playing ? '' : 'paused'}`} style={{ height: `${height}%`, animationDelay: `${index * -55}ms`, animationDuration: `${650 + (index % 6) * 95}ms` }} />)}
                  </div>
                  <div className="mt-4"><input aria-label="Track progress" type="range" min="0" max="224" value={elapsed} onChange={(event) => setElapsed(Number(event.target.value))} className="h-1 w-full cursor-pointer appearance-none rounded-full bg-white/10 accent-lime" /><div className="mt-2 flex justify-between text-[9px] font-medium text-white/30"><span>{time(elapsed)}</span><span>−{time(224 - elapsed)}</span></div></div>
                  <div className="mt-3 flex items-center justify-between"><div className="flex items-center gap-2"><Volume2 size={14} className="text-white/30" /><input aria-label="Volume" type="range" min="0" max="100" value={volume} onChange={(event) => setVolume(Number(event.target.value))} className="h-1 w-16 cursor-pointer appearance-none rounded-full bg-white/10 accent-white/60 sm:w-24" /></div><div className="flex items-center gap-5"><button onClick={() => skip(-1)} className="text-white/50 transition hover:text-white" aria-label="Previous track"><SkipBack size={19} fill="currentColor" /></button><button onClick={() => { setPlaying((value) => !value); playPop(); }} className="flex h-11 w-11 items-center justify-center rounded-full bg-white text-black shadow-lg transition hover:scale-105" aria-label={playing ? 'Pause music' : 'Play music'}>{playing ? <Pause size={18} fill="currentColor" /> : <Play size={18} fill="currentColor" />}</button><button onClick={() => skip(1)} className="text-white/50 transition hover:text-white" aria-label="Next track"><SkipForward size={19} fill="currentColor" /></button></div><button className="hidden text-white/30 hover:text-white sm:block" aria-label="Open music queue"><ChevronRight size={17} /></button></div>
                </div>
              ) : (
                <div className="min-h-[398px] rounded-[24px] border border-white/[0.07] bg-gradient-to-br from-white/[0.045] to-transparent p-5 sm:p-6">
                  <div className="flex items-center justify-between"><div><p className="text-[9px] uppercase tracking-[0.16em] text-white/30">System activity</p><h3 className="mt-2 text-xl font-semibold tracking-[-0.03em]">Running beautifully.</h3></div><span className="flex items-center gap-1.5 rounded-full bg-lime/[0.07] px-2.5 py-1 text-[8px] text-lime/60"><span className="h-1.5 w-1.5 animate-pulse rounded-full bg-lime" /> Live</span></div>
                  <div className="mt-7 grid grid-cols-2 gap-3">
                    <div className="rounded-2xl border border-white/[0.06] bg-black/20 p-4"><Cpu size={17} className="text-lavender" /><p className="mt-5 text-3xl font-semibold tracking-[-0.06em]">{cpu}<span className="text-base text-white/30">%</span></p><p className="mt-1 text-[9px] text-white/30">CPU load</p><div className="mt-4 flex h-8 items-end gap-1">{[30, 45, 25, 55, 40, 70, 48, 65, 35, 60, 42, cpu * 1.5].map((height, index) => <span key={index} className="flex-1 rounded-sm bg-lavender/40 transition-all" style={{ height: `${Math.min(100, height)}%` }} />)}</div></div>
                    <div className="rounded-2xl border border-white/[0.06] bg-black/20 p-4"><MemoryStick size={17} className="text-lime" /><p className="mt-5 text-3xl font-semibold tracking-[-0.06em]">{memory.toFixed(1)}<span className="ml-1 text-base text-white/30">GB</span></p><p className="mt-1 text-[9px] text-white/30">of 24 GB unified</p><div className="mt-4 h-2 rounded-full bg-white/[0.06]"><div className="h-full rounded-full bg-gradient-to-r from-lime/40 to-lime transition-all duration-1000" style={{ width: `${memory / 24 * 100}%` }} /></div><p className="mt-3 text-[8px] text-white/25">Memory pressure: low</p></div>
                  </div>
                  <div className="mt-3 grid grid-cols-3 gap-3"><div className="rounded-xl bg-white/[0.035] p-3"><BatteryMedium size={16} className="text-white/45" /><p className="mt-3 text-sm font-medium">84%</p><p className="mt-1 text-[8px] text-white/25">Battery</p></div><div className="rounded-xl bg-white/[0.035] p-3"><Wifi size={16} className="text-white/45" /><p className="mt-3 text-sm font-medium">Studio</p><p className="mt-1 text-[8px] text-white/25">Wi-Fi 6E</p></div><div className="rounded-xl bg-white/[0.035] p-3"><Bluetooth size={16} className="text-white/45" /><p className="mt-3 text-sm font-medium">2 on</p><p className="mt-1 text-[8px] text-white/25">Devices</p></div></div>
                </div>
              )}
              <div className="mt-4 flex items-center justify-center gap-2 text-[9px] text-white/25"><span className="h-1 w-1 rounded-full bg-lime/50" /> Lightweight by design. Delightful by nature.</div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
