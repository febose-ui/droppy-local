import { ArrowUp, ArrowUpRight, Droplet, ShieldCheck } from 'lucide-react';
import { playPop } from '../utils/sound';

interface FooterProps {
  onDownload: () => void;
}

export default function Footer({ onDownload }: FooterProps) {
  return (
    <footer className="relative overflow-hidden border-t border-white/[0.07] pb-8 pt-20 sm:pt-24">
      <div className="pointer-events-none absolute bottom-[-250px] left-1/2 h-[400px] w-[800px] -translate-x-1/2 rounded-full bg-lime/[0.05] blur-[120px]" />
      <div className="page-shell relative">
        <div className="flex flex-col items-center pb-20 text-center sm:pb-24"><div className="mb-6 flex h-12 w-12 items-center justify-center rounded-2xl bg-lime text-black shadow-glow"><Droplet size={23} fill="currentColor" /></div><h2 className="max-w-2xl text-balance text-4xl font-semibold tracking-[-0.05em] sm:text-5xl">Give your notch a job.</h2><p className="mt-4 text-sm text-white/35">It’s been sitting there long enough.</p><button onClick={() => { playPop(); onDownload(); }} className="button-primary mt-7 !px-6">Try Droppy for free<ArrowUpRight size={16} /></button></div>

        <div className="grid gap-10 border-t border-white/[0.07] py-10 sm:grid-cols-2 lg:grid-cols-[1.4fr_0.7fr_0.7fr_1fr]">
          <div><a href="#top" className="flex items-center gap-2.5"><span className="flex h-7 w-7 items-center justify-center rounded-lg bg-lime text-black"><Droplet size={15} fill="currentColor" /></span><span className="text-lg font-semibold tracking-[-0.04em]">droppy</span></a><p className="mt-4 max-w-xs text-xs leading-5 text-white/30">A tiny, thoughtful productivity layer for the Mac you already love.</p></div>
          <div><p className="mb-4 text-[10px] font-semibold uppercase tracking-[0.15em] text-white/35">Product</p><div className="space-y-3 text-xs text-white/45"><a href="#features" className="block transition hover:text-white">Features</a><a href="#droplets" className="block transition hover:text-white">Droplets</a><a href="#pricing" className="block transition hover:text-white">Pricing</a><button onClick={onDownload} className="block transition hover:text-white">Download</button></div></div>
          <div><p className="mb-4 text-[10px] font-semibold uppercase tracking-[0.15em] text-white/35">Company</p><div className="space-y-3 text-xs text-white/45"><a href="mailto:hello@getdroppy.app" className="block transition hover:text-white">Contact</a><a href="#faq" className="block transition hover:text-white">Support</a><a href="#faq" className="block transition hover:text-white">Privacy</a><a href="#faq" className="block transition hover:text-white">License</a></div></div>
          <div className="space-y-2.5"><div className="inline-flex items-center gap-2 rounded-full border border-lime/10 bg-lime/[0.04] px-3 py-2 text-[10px] text-lime/60"><span className="h-1.5 w-1.5 rounded-full bg-lime shadow-[0_0_8px_rgba(199,244,100,0.5)]" /> All systems operational</div><div className="flex items-center gap-2 px-1 text-[10px] text-white/25"><ShieldCheck size={12} /> Notarized by Apple</div></div>
        </div>

        <div className="flex flex-col items-center justify-between gap-4 border-t border-white/[0.07] pt-6 text-[10px] text-white/25 sm:flex-row"><p>© 2026 Droppy. Made for Mac, with care.</p><div className="flex items-center gap-5"><span>macOS 13+</span><span>Version 1.0</span><button onClick={() => window.scrollTo({ top: 0, behavior: 'smooth' })} className="flex items-center gap-1.5 transition hover:text-white">Back to top<ArrowUp size={11} /></button></div></div>
      </div>
    </footer>
  );
}
