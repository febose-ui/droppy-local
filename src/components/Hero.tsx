import { Apple, ArrowDown, ArrowUpRight, Check, Cpu, FileImage, MousePointer2, ShieldCheck, Sparkles } from 'lucide-react';
import { playPop } from '../utils/sound';

interface HeroProps {
  onDownload: () => void;
  onSimulator: () => void;
}

const badges = [
  { icon: Apple, label: 'Apple Silicon + Intel' },
  { icon: Cpu, label: '< 15 MB memory' },
  { icon: ShieldCheck, label: '100% on-device' },
];

export default function Hero({ onDownload, onSimulator }: HeroProps) {
  return (
    <section id="top" className="soft-noise relative flex min-h-[850px] items-center overflow-hidden pb-28 pt-36 sm:pt-40">
      <div className="pointer-events-none absolute left-1/2 top-[18%] h-[520px] w-[850px] -translate-x-1/2 rounded-full bg-lavender/[0.07] blur-[130px]" />
      <div className="pointer-events-none absolute left-[12%] top-[34%] h-56 w-56 rounded-full bg-lime/[0.055] blur-[100px]" />

      <div className="page-shell relative z-10 text-center">
        <div className="eyebrow mb-7 !normal-case !tracking-normal !text-white/65">
          <span className="relative flex h-2 w-2">
            <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-lime opacity-50" />
            <span className="relative inline-flex h-2 w-2 rounded-full bg-lime" />
          </span>
          Meet your Mac’s new favorite place
          <ArrowUpRight size={12} />
        </div>

        <h1 className="mx-auto max-w-[1050px] text-balance text-[52px] font-semibold leading-[0.98] tracking-[-0.065em] text-white sm:text-[76px] lg:text-[96px]">
          The notch is now your Mac’s
          <span className="block bg-gradient-to-r from-lime via-[#e1ffad] to-lavender bg-clip-text text-transparent">productivity superpower.</span>
        </h1>
        <p className="mx-auto mt-7 max-w-[620px] text-pretty text-lg leading-8 text-white/50 sm:text-xl">
          Drop files, keep clips, and control your Mac from the one place you never thought to use. No windows. No detours.
        </p>

        <div className="mt-9 flex flex-col items-center justify-center gap-3 sm:flex-row">
          <button onClick={() => { playPop(); onDownload(); }} className="button-primary w-full !px-6 !py-3.5 sm:w-auto">
            Download free trial
            <ArrowDown size={17} />
          </button>
          <button onClick={() => { playPop(); onSimulator(); }} className="button-secondary group w-full !px-6 !py-3.5 sm:w-auto">
            <MousePointer2 size={16} className="text-lime" />
            Test the simulator
            <ArrowUpRight size={15} className="transition-transform group-hover:translate-x-0.5 group-hover:-translate-y-0.5" />
          </button>
        </div>
        <p className="mt-4 text-xs text-white/30">Free for 3 days. Every feature unlocked. No card required.</p>

        <div className="mx-auto mt-12 flex max-w-2xl flex-wrap items-center justify-center gap-x-7 gap-y-3">
          {badges.map(({ icon: Icon, label }) => (
            <div key={label} className="flex items-center gap-2 text-xs font-medium text-white/40">
              <Icon size={15} className="text-white/55" />
              {label}
            </div>
          ))}
        </div>

        <div className="relative mx-auto mt-16 h-[130px] max-w-[820px] sm:mt-20">
          <div className="absolute left-1/2 top-0 h-9 w-[220px] -translate-x-1/2 rounded-b-[20px] border-x border-b border-white/10 bg-black shadow-[0_18px_60px_rgba(0,0,0,0.65)]">
            <div className="absolute right-5 top-3 h-2 w-2 rounded-full bg-[#182d32] shadow-[inset_0_0_3px_rgba(117,201,255,0.55)]" />
            <div className="absolute left-5 top-[13px] h-1.5 w-1.5 rounded-full bg-lime/80" />
          </div>
          <div className="absolute left-[4%] top-14 hidden w-[190px] rotate-[-7deg] animate-float rounded-2xl border border-white/10 bg-[#17171b]/90 p-3 text-left shadow-2xl backdrop-blur-xl sm:block">
            <div className="flex items-center gap-3">
              <div className="flex h-10 w-10 items-center justify-center rounded-xl bg-lavender/15 text-lavender"><FileImage size={20} /></div>
              <div><p className="text-xs font-medium">Campaign.zip</p><p className="mt-1 text-[10px] text-white/35">Ready to drop</p></div>
            </div>
          </div>
          <div className="absolute right-[3%] top-16 hidden w-[200px] rotate-[7deg] animate-float-slow rounded-2xl border border-white/10 bg-[#17171b]/90 p-3 text-left shadow-2xl backdrop-blur-xl sm:block">
            <div className="flex items-center gap-3">
              <div className="flex h-10 w-10 items-center justify-center rounded-xl bg-lime/10 text-lime"><Sparkles size={20} /></div>
              <div><p className="text-xs font-medium">Text extracted</p><p className="mt-1 flex items-center gap-1 text-[10px] text-white/35"><Check size={10} className="text-lime" /> Copied to clipboard</p></div>
            </div>
          </div>
          <div className="absolute left-1/2 top-[76px] flex -translate-x-1/2 items-center gap-2 whitespace-nowrap rounded-full border border-white/[0.07] bg-white/[0.025] px-4 py-2 text-[11px] text-white/30">
            <span className="h-1 w-1 rounded-full bg-lime" />
            Your workflow, one inch higher
          </div>
        </div>
      </div>
    </section>
  );
}
