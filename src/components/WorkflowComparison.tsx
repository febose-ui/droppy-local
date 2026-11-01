import { useState } from 'react';
import { ArrowDownToLine, ArrowRight, Check, FileImage, FileText, Folder, MousePointer2, Search, Sparkles, X } from 'lucide-react';
import { playPop } from '../utils/sound';

type Workflow = 'before' | 'after';

export default function WorkflowComparison() {
  const [active, setActive] = useState<Workflow>('after');

  return (
    <section id="workflow" className="relative py-24 sm:py-32">
      <div className="page-shell">
        <div className="mx-auto mb-12 max-w-3xl text-center sm:mb-16"><div className="eyebrow mb-5"><MousePointer2 size={12} className="text-lime" /> Less wandering. More doing.</div><h2 className="section-title">The shortest distance<br />between here and done.</h2><p className="section-copy mx-auto mt-5 max-w-xl">Stop excavating Finder windows. Droppy turns a multi-window detour into one effortless drop.</p></div>

        <div className="mb-6 flex justify-center"><div className="inline-flex rounded-full border border-white/[0.08] bg-white/[0.03] p-1">{(['before', 'after'] as Workflow[]).map((item) => <button key={item} onClick={() => { setActive(item); playPop(); }} className={`rounded-full px-5 py-2 text-xs font-medium capitalize transition ${active === item ? 'bg-white/10 text-white shadow-sm' : 'text-white/35 hover:text-white/60'}`}>{item === 'before' ? 'Before Droppy' : 'With Droppy'}</button>)}</div></div>

        <div className="grid gap-5 lg:grid-cols-[1fr_60px_1fr] lg:items-center">
          <button onClick={() => { setActive('before'); playPop(); }} className={`group relative min-h-[440px] overflow-hidden rounded-[30px] border p-5 text-left transition duration-500 sm:p-7 ${active === 'before' ? 'border-white/20 bg-[#141417]' : 'border-white/[0.07] bg-[#0e0e10] opacity-60 hover:opacity-90'}`}>
            <div className="flex items-center justify-between"><div><span className="text-[10px] font-medium uppercase tracking-[0.16em] text-red-300/50">The old way</span><h3 className="mt-2 text-xl font-semibold tracking-[-0.03em]">Window gymnastics.</h3></div><span className="rounded-full bg-red-400/[0.07] px-3 py-1 text-[9px] text-red-200/45">6+ steps</span></div>
            <div className="relative mt-7 h-[310px] overflow-hidden rounded-2xl border border-white/[0.07] bg-[#242128]">
              <div className="absolute left-7 top-8 w-[75%] rotate-[-3deg] rounded-xl border border-white/10 bg-[#d6d6d3] text-[#303033] shadow-2xl transition duration-500 group-hover:-translate-x-1">
                <div className="flex h-7 items-center gap-1.5 rounded-t-xl bg-[#bababc] px-3"><span className="h-2 w-2 rounded-full bg-[#ef6a62]" /><span className="h-2 w-2 rounded-full bg-[#e8bd54]" /><span className="h-2 w-2 rounded-full bg-[#62c354]" /><span className="ml-3 text-[8px] font-medium">Documents / Work / Final / Really final</span></div>
                <div className="grid grid-cols-4 gap-3 p-4">{Array.from({ length: 8 }, (_, index) => <div key={index} className="flex flex-col items-center gap-1"><Folder size={26} fill="#80a9ce" className="text-[#668dad]" /><span className="text-[6px]">Folder {index + 1}</span></div>)}</div>
              </div>
              <div className="absolute bottom-5 right-4 w-[72%] rotate-[4deg] rounded-xl border border-white/10 bg-[#eeeeeb] text-[#303033] shadow-2xl transition duration-500 group-hover:translate-x-1">
                <div className="flex h-7 items-center gap-1.5 rounded-t-xl bg-[#c8c8c8] px-3"><X size={9} /><span className="ml-2 text-[8px] font-medium">Untitled — 47 items</span><Search size={10} className="ml-auto" /></div>
                <div className="space-y-2 p-4">{['IMG_0482.png', 'presentation-final.key', 'notes copy 2.txt'].map((name, index) => <div key={name} className="flex items-center gap-2 rounded bg-black/[0.04] p-2 text-[7px]">{index === 0 ? <FileImage size={13} /> : <FileText size={13} />}{name}</div>)}</div>
              </div>
              <div className="absolute bottom-3 left-4 flex items-center gap-2 rounded-full bg-black/45 px-3 py-1.5 text-[8px] text-white/50 backdrop-blur"><MousePointer2 size={10} /> Where did that file go?</div>
            </div>
          </button>

          <div className="hidden justify-center lg:flex"><div className="flex h-11 w-11 items-center justify-center rounded-full border border-white/[0.08] bg-white/[0.03] text-white/25"><ArrowRight size={18} /></div></div>

          <button onClick={() => { setActive('after'); playPop(); }} className={`group relative min-h-[440px] overflow-hidden rounded-[30px] border p-5 text-left transition duration-500 sm:p-7 ${active === 'after' ? 'border-lime/25 bg-[#121510] shadow-glow' : 'border-white/[0.07] bg-[#0e0e10] opacity-60 hover:opacity-90'}`}>
            <div className="absolute -right-20 top-0 h-72 w-72 rounded-full bg-lime/[0.07] blur-[80px]" />
            <div className="relative flex items-center justify-between"><div><span className="text-[10px] font-medium uppercase tracking-[0.16em] text-lime/60">The Droppy way</span><h3 className="mt-2 text-xl font-semibold tracking-[-0.03em]">Drop. Done.</h3></div><span className="rounded-full bg-lime/[0.08] px-3 py-1 text-[9px] text-lime/70">1 step</span></div>
            <div className="relative mt-7 h-[310px] overflow-hidden rounded-2xl border border-lime/[0.09] bg-[radial-gradient(circle_at_70%_70%,#283b35,transparent_55%),#181820]">
              <div className="absolute left-1/2 top-0 h-7 w-32 -translate-x-1/2 rounded-b-xl bg-black" />
              <div className="absolute left-1/2 top-5 w-[88%] -translate-x-1/2 rounded-2xl border border-white/10 bg-black/90 p-4 shadow-[0_20px_50px_rgba(0,0,0,0.5)] backdrop-blur-xl transition duration-500 group-hover:-translate-y-1">
                <div className="flex items-center gap-2 border-b border-white/[0.07] pb-3"><span className="flex h-6 w-6 items-center justify-center rounded-lg bg-lime text-black"><ArrowDownToLine size={13} /></span><span className="text-[10px] font-medium text-white">Your shelf</span><span className="ml-auto text-[8px] text-white/30">3 items</span></div>
                <div className="mt-3 grid grid-cols-3 gap-2">{['Hero.png', 'Notes.pdf', 'Data.zip'].map((name, index) => <div key={name} className="rounded-xl border border-white/[0.07] bg-white/[0.04] p-2"><div className={`flex h-12 items-center justify-center rounded-lg ${index === 0 ? 'bg-lavender/15 text-lavender' : 'bg-white/[0.05] text-white/45'}`}>{index === 0 ? <FileImage size={19} /> : <FileText size={19} />}</div><p className="mt-2 truncate text-[7px] text-white/65">{name}</p><p className="mt-1 text-[6px] text-white/25">Ready</p></div>)}</div>
                <div className="mt-3 flex items-center justify-center gap-1.5 rounded-lg bg-lime py-2 text-[8px] font-semibold text-black"><Check size={11} /> Share all</div>
              </div>
              <div className="absolute bottom-5 left-1/2 flex -translate-x-1/2 items-center gap-2 whitespace-nowrap rounded-full border border-lime/10 bg-lime/[0.05] px-3 py-1.5 text-[8px] text-lime/60"><Sparkles size={10} /> That’s it. Really.</div>
            </div>
          </button>
        </div>
      </div>
    </section>
  );
}
