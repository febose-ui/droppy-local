import { ArrowRight, Check, CreditCard, Infinity as InfinityIcon, RefreshCcw, ShieldCheck, Sparkles } from 'lucide-react';
import type { DownloadPlan } from '../App';
import { playPop } from '../utils/sound';

interface PricingProps {
  onDownload: (plan: DownloadPlan) => void;
}

const trialFeatures = ['Every feature, fully unlocked', 'File shelf + Floating Basket', 'Smart clipboard and Vision OCR', 'All current Droplets'];
const lifetimeFeatures = ['Yours forever. One payment.', 'All future Droplet updates', 'Use on up to 3 personal Macs', 'Friendly, human support'];

export default function Pricing({ onDownload }: PricingProps) {
  return (
    <section id="pricing" className="relative py-24 sm:py-32">
      <div className="page-shell">
        <div className="mx-auto mb-12 max-w-3xl text-center sm:mb-16"><div className="eyebrow mb-5"><CreditCard size={12} className="text-lime" /> Refreshingly simple</div><h2 className="section-title">Buy it once.<br /><span className="text-white/30">Use it forever.</span></h2><p className="section-copy mx-auto mt-5 max-w-lg">No subscriptions. No seat math. No surprise renewal hiding in your inbox.</p></div>

        <div className="mx-auto grid max-w-4xl gap-5 md:grid-cols-2">
          <article className="relative flex flex-col rounded-[30px] border border-white/[0.09] bg-[#101013] p-7 transition duration-500 hover:border-white/20 sm:p-9">
            <div className="flex items-center justify-between"><span className="text-sm font-medium text-white/60">Free trial</span><span className="rounded-full border border-white/[0.08] px-3 py-1 text-[9px] text-white/35">3 days</span></div>
            <div className="mt-8 flex items-end gap-2"><span className="text-6xl font-semibold tracking-[-0.065em]">$0</span><span className="pb-2 text-xs text-white/30">for 3 days</span></div>
            <p className="mt-4 text-sm leading-6 text-white/40">Take the whole app for a spin. Nothing is locked, including future Droplets.</p>
            <div className="my-7 h-px bg-white/[0.07]" />
            <ul className="space-y-3.5">{trialFeatures.map((feature) => <li key={feature} className="flex items-center gap-3 text-[13px] text-white/55"><Check size={15} className="text-white/35" />{feature}</li>)}</ul>
            <button onClick={() => { playPop(); onDownload('trial'); }} className="button-secondary mt-9 w-full !py-3.5">Start free trial<ArrowRight size={15} /></button>
            <p className="mt-3 text-center text-[10px] text-white/25">No credit card. No automatic charge.</p>
          </article>

          <article className="relative flex flex-col overflow-hidden rounded-[30px] border border-lime/25 bg-[#13170f] p-7 shadow-glow transition duration-500 hover:border-lime/40 sm:p-9">
            <div className="absolute -right-16 -top-16 h-64 w-64 rounded-full bg-lime/[0.09] blur-[70px]" />
            <div className="relative flex items-center justify-between"><span className="text-sm font-medium text-lime">Lifetime license</span><span className="flex items-center gap-1.5 rounded-full bg-lime px-3 py-1 text-[9px] font-semibold text-black"><Sparkles size={10} /> Most popular</span></div>
            <div className="relative mt-8 flex items-end gap-2"><span className="text-6xl font-semibold tracking-[-0.065em]">$14.99</span><span className="pb-2 text-xs text-lime/40">one time</span></div>
            <p className="relative mt-4 text-sm leading-6 text-white/45">A small tool with a permanent home on your Mac. Pay once and keep it forever.</p>
            <div className="my-7 h-px bg-lime/[0.1]" />
            <ul className="space-y-3.5">{lifetimeFeatures.map((feature) => <li key={feature} className="flex items-center gap-3 text-[13px] text-white/65"><Check size={15} className="text-lime" />{feature}</li>)}</ul>
            <button onClick={() => { playPop(); onDownload('lifetime'); }} className="button-primary mt-9 w-full !py-3.5">Get lifetime access<ArrowRight size={15} /></button>
            <p className="mt-3 text-center text-[10px] text-white/30">Secure checkout · 14-day refund policy</p>
          </article>
        </div>

        <div className="mx-auto mt-8 flex max-w-4xl flex-wrap items-center justify-center gap-x-8 gap-y-3 text-[11px] text-white/30"><span className="flex items-center gap-2"><InfinityIcon size={14} /> Lifetime updates</span><span className="flex items-center gap-2"><RefreshCcw size={13} /> 14-day money back</span><span className="flex items-center gap-2"><ShieldCheck size={14} /> Private by design</span></div>
      </div>
    </section>
  );
}
