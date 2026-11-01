import { useState } from 'react';
import type { MouseEvent } from 'react';
import { Activity, ArrowRight, Check, Cpu, FileImage, Fingerprint, Gauge, Layers3, MousePointer2, Music2, ScanText, ShieldCheck, ShoppingBasket, Sparkles, Zap } from 'lucide-react';
import { playPop, playSuccess } from '../utils/sound';

export default function BentoFeatures() {
  const [ocrDone, setOcrDone] = useState(false);
  const [activeDroplet, setActiveDroplet] = useState('Music');
  const [basketPosition, setBasketPosition] = useState({ x: 62, y: 55 });

  const moveBasket = (event: MouseEvent<HTMLElement>) => {
    const rect = event.currentTarget.getBoundingClientRect();
    setBasketPosition({
      x: Math.max(20, Math.min(80, ((event.clientX - rect.left) / rect.width) * 100)),
      y: Math.max(30, Math.min(72, ((event.clientY - rect.top) / rect.height) * 100)),
    });
  };

  return (
    <section id="features" className="relative py-24 sm:py-32">
      <div className="page-shell">
        <div className="mb-12 flex flex-col justify-between gap-6 sm:mb-16 lg:flex-row lg:items-end">
          <div className="max-w-2xl"><div className="eyebrow mb-5"><Sparkles size={12} className="text-lime" /> Small footprint. Big range.</div><h2 className="section-title">Everything you need.<br /><span className="text-white/30">Nothing in your way.</span></h2></div>
          <p className="section-copy max-w-sm lg:pb-1">Thoughtful tools that appear exactly when you need them—and disappear when you don’t.</p>
        </div>

        <div className="grid grid-cols-1 gap-4 lg:grid-cols-12">
          <article onMouseMove={moveBasket} className="group relative min-h-[470px] overflow-hidden rounded-[30px] border border-white/[0.08] bg-[#101013] p-7 transition duration-500 hover:border-lime/20 sm:p-9 lg:col-span-7 lg:row-span-2">
            <div className="absolute -right-24 -top-24 h-80 w-80 rounded-full bg-lime/[0.07] blur-[90px] transition duration-700 group-hover:bg-lime/[0.11]" />
            <div className="relative z-10 max-w-md"><div className="mb-5 flex h-11 w-11 items-center justify-center rounded-2xl border border-lime/15 bg-lime/10 text-lime"><ShoppingBasket size={21} /></div><h3 className="text-2xl font-semibold tracking-[-0.035em]">A shelf that follows you.</h3><p className="mt-3 max-w-sm text-sm leading-6 text-white/45">Shake your cursor to summon the Floating Basket. Stage files where your work is, not where your windows aren’t.</p></div>
            <div className="absolute inset-x-0 bottom-0 h-[265px] overflow-hidden rounded-t-[28px] border-t border-white/[0.06] bg-[radial-gradient(circle_at_50%_100%,rgba(199,244,100,0.08),transparent_60%)]">
              <div className="absolute left-8 top-10 w-40 rounded-xl border border-white/[0.07] bg-white/[0.035] p-3 opacity-50"><div className="h-2 w-20 rounded bg-white/15" /><div className="mt-2 h-2 w-28 rounded bg-white/[0.07]" /><div className="mt-5 h-16 rounded-lg bg-white/[0.04]" /></div>
              <div className="absolute bottom-8 right-8 w-44 rounded-xl border border-white/[0.07] bg-white/[0.035] p-3 opacity-40"><div className="h-2 w-24 rounded bg-white/15" /><div className="mt-2 h-2 w-16 rounded bg-white/[0.07]" /><div className="mt-5 h-12 rounded-lg bg-white/[0.04]" /></div>
              <div className="pointer-events-none absolute z-10 transition-all duration-300 ease-out" style={{ left: `${basketPosition.x}%`, top: `${basketPosition.y}%` }}>
                <div className="relative w-[210px] -translate-x-1/2 rounded-2xl border border-lime/20 bg-[#191d15]/95 p-3 shadow-[0_20px_50px_rgba(0,0,0,0.5)] backdrop-blur-xl">
                  <div className="flex items-center gap-2 border-b border-white/[0.06] pb-2"><ShoppingBasket size={13} className="text-lime" /><span className="text-[10px] font-medium">Drop anything</span><span className="ml-auto h-1.5 w-1.5 rounded-full bg-lime" /></div>
                  <div className="mt-2 flex items-center gap-2 rounded-lg bg-white/[0.04] p-2"><FileImage size={15} className="text-lavender" /><div><p className="text-[9px]">Hero-final.png</p><p className="text-[7px] text-white/30">2.4 MB</p></div><Check size={12} className="ml-auto text-lime" /></div>
                </div>
                <MousePointer2 size={20} fill="#08080a" className="absolute -bottom-6 -right-2 rotate-[-15deg] text-white drop-shadow-lg" />
              </div>
            </div>
            <span className="absolute bottom-5 left-7 z-10 text-[10px] text-white/25 transition group-hover:text-lime/60">Move your cursor here</span>
          </article>

          <article className="group relative min-h-[330px] overflow-hidden rounded-[30px] border border-white/[0.08] bg-[#111114] p-7 transition duration-500 hover:border-lavender/25 sm:p-8 lg:col-span-5">
            <div className="absolute right-0 top-0 h-52 w-52 rounded-full bg-lavender/[0.09] blur-[70px]" />
            <div className="relative z-10"><div className="mb-5 flex h-11 w-11 items-center justify-center rounded-2xl border border-lavender/15 bg-lavender/10 text-lavender"><ScanText size={21} /></div><h3 className="text-2xl font-semibold tracking-[-0.035em]">Your screenshots, searchable.</h3><p className="mt-3 text-sm leading-6 text-white/45">Apple Vision finds the words in any image. Extract, copy, done.</p></div>
            <div className="absolute inset-x-7 bottom-7 flex gap-3 sm:inset-x-8">
              <div className="relative flex-1 overflow-hidden rounded-2xl border border-white/[0.08] bg-gradient-to-br from-[#31303b] to-[#1b2128] p-4"><div className="h-1.5 w-16 rounded-full bg-white/20" /><div className="mt-2 h-1.5 w-24 rounded-full bg-white/10" /><div className="mt-2 h-1.5 w-20 rounded-full bg-white/10" /><div className={`absolute inset-0 border-2 border-lavender/60 transition-all duration-700 ${ocrDone ? 'opacity-100' : 'opacity-0'}`}><span className="absolute right-1 top-1 rounded bg-lavender px-1.5 py-0.5 text-[7px] font-bold text-black">TEXT FOUND</span></div></div>
              <button onClick={() => { setOcrDone((value) => !value); if (!ocrDone) playSuccess(); else playPop(); }} className={`flex w-[46%] flex-col items-start justify-between rounded-2xl border p-3 text-left transition ${ocrDone ? 'border-lime/25 bg-lime/[0.08]' : 'border-white/[0.08] bg-white/[0.035] hover:bg-white/[0.06]'}`}><span className={`flex h-7 w-7 items-center justify-center rounded-lg ${ocrDone ? 'bg-lime text-black' : 'bg-lavender/15 text-lavender'}`}>{ocrDone ? <Check size={14} /> : <ScanText size={14} />}</span><span><span className="block text-[10px] font-medium">{ocrDone ? 'Text copied' : 'Extract text'}</span><span className="mt-1 block text-[8px] text-white/30">{ocrDone ? 'Ready to paste' : 'On-device OCR'}</span></span></button>
            </div>
          </article>

          <article className="group relative min-h-[330px] overflow-hidden rounded-[30px] border border-white/[0.08] bg-[#111114] p-7 transition duration-500 hover:border-lime/20 sm:p-8 lg:col-span-5">
            <div className="mb-5 flex h-11 w-11 items-center justify-center rounded-2xl border border-white/10 bg-white/[0.05] text-white/70"><Layers3 size={21} /></div><h3 className="text-2xl font-semibold tracking-[-0.035em]">Tiny tools. Infinite uses.</h3><p className="mt-3 text-sm leading-6 text-white/45">Build your own notch with modular Droplets.</p>
            <div className="mt-7 grid grid-cols-3 gap-2">
              {[{ name: 'Music', icon: Music2 }, { name: 'Activity', icon: Activity }, { name: 'Shortcuts', icon: Zap }].map(({ name, icon: Icon }) => <button key={name} onClick={() => { setActiveDroplet(name); playPop(); }} className={`flex flex-col items-center gap-3 rounded-2xl border py-4 transition ${activeDroplet === name ? 'border-lime/20 bg-lime/[0.07] text-lime' : 'border-white/[0.07] bg-white/[0.025] text-white/35 hover:bg-white/[0.05]'}`}><Icon size={20} /><span className="text-[9px]">{name}</span></button>)}
            </div>
            <div className="mt-3 flex items-center gap-2 rounded-xl border border-white/[0.06] bg-black/20 p-3"><span className="flex h-6 w-6 items-center justify-center rounded-md bg-white/[0.06] text-[8px] text-lime">+</span><span className="text-[9px] text-white/35">More Droplets. Your call.</span><ArrowRight size={12} className="ml-auto text-white/25" /></div>
          </article>

          <article className="group relative min-h-[300px] overflow-hidden rounded-[30px] border border-white/[0.08] bg-[#111114] p-7 transition duration-500 hover:border-lime/20 sm:p-8 lg:col-span-4">
            <div className="absolute -bottom-16 -right-16 h-56 w-56 rounded-full border border-lime/[0.06] transition duration-700 group-hover:scale-110" /><div className="absolute -bottom-8 -right-8 h-40 w-40 rounded-full border border-lime/[0.08] transition duration-700 group-hover:scale-110" />
            <div className="mb-5 flex h-11 w-11 items-center justify-center rounded-2xl border border-lime/15 bg-lime/10 text-lime"><ShieldCheck size={21} /></div><h3 className="text-2xl font-semibold tracking-[-0.035em]">Private by default.</h3><p className="mt-3 text-sm leading-6 text-white/45">No cloud. No tracking. No mysterious uploads. Your files and clipboard never leave your Mac.</p>
            <div className="mt-7 flex items-center gap-2 text-[10px] text-lime/65"><Fingerprint size={15} /> On-device. Always.<span className="ml-auto h-2 w-2 rounded-full bg-lime shadow-[0_0_12px_#c7f464]" /></div>
          </article>

          <article className="group relative min-h-[300px] overflow-hidden rounded-[30px] border border-white/[0.08] bg-[#111114] p-7 transition duration-500 hover:border-lavender/20 sm:p-8 lg:col-span-8">
            <div className="grid h-full gap-8 sm:grid-cols-[1fr_210px] sm:items-center">
              <div><div className="mb-5 flex h-11 w-11 items-center justify-center rounded-2xl border border-lavender/15 bg-lavender/10 text-lavender"><Gauge size={21} /></div><h3 className="text-2xl font-semibold tracking-[-0.035em]">Native means you won’t notice it.</h3><p className="mt-3 max-w-md text-sm leading-6 text-white/45">Built in Swift, not wrapped in Electron. Instant animations, tiny memory usage, and all-day battery life.</p><div className="mt-6 flex flex-wrap gap-2">{['SwiftUI', 'Universal binary', 'macOS 13+'].map((tag) => <span key={tag} className="rounded-full border border-white/[0.07] bg-white/[0.03] px-3 py-1.5 text-[9px] text-white/40">{tag}</span>)}</div></div>
              <div className="relative mx-auto flex h-44 w-44 items-center justify-center rounded-full bg-[conic-gradient(#c7f464_0deg,#c7f464_42deg,rgba(255,255,255,0.05)_42deg)] shadow-[0_0_60px_rgba(199,244,100,0.07)] transition duration-700 group-hover:rotate-6"><div className="flex h-[154px] w-[154px] flex-col items-center justify-center rounded-full bg-[#111114]"><Cpu size={18} className="mb-2 text-lime/60" /><span className="text-4xl font-semibold tracking-[-0.06em]">&lt;15</span><span className="mt-1 text-[9px] uppercase tracking-[0.2em] text-white/30">MB memory</span></div></div>
            </div>
          </article>
        </div>
      </div>
    </section>
  );
}
