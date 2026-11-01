import { useEffect, useRef, useState } from 'react';
import type { DragEvent } from 'react';
import { ArrowDownToLine, ArrowRight, Check, CheckCircle2, Copy, Droplet, Folder, KeyRound, Laptop, Loader2, LockKeyhole, ShieldCheck, X } from 'lucide-react';
import type { DownloadPlan } from '../App';
import { playDrop, playPop, playSuccess } from '../utils/sound';

interface DownloadModalProps {
  plan: DownloadPlan;
  onClose: () => void;
}

type Stage = 'ready' | 'downloading' | 'complete';

const createKey = () => {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const values = crypto.getRandomValues(new Uint8Array(16));
  const raw = Array.from(values, (value) => alphabet[value % alphabet.length]).join('');
  return `DRP-${raw.slice(0, 4)}-${raw.slice(4, 8)}-${raw.slice(8, 12)}`;
};

export default function DownloadModal({ plan, onClose }: DownloadModalProps) {
  const [stage, setStage] = useState<Stage>('ready');
  const [progress, setProgress] = useState(0);
  const [installed, setInstalled] = useState(false);
  const [draggingApp, setDraggingApp] = useState(false);
  const [licenseKey, setLicenseKey] = useState('');
  const [copied, setCopied] = useState(false);
  const closeRef = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    closeRef.current?.focus();
    const onKeyDown = (event: KeyboardEvent) => { if (event.key === 'Escape') onClose(); };
    window.addEventListener('keydown', onKeyDown);
    return () => {
      document.body.style.overflow = previousOverflow;
      window.removeEventListener('keydown', onKeyDown);
    };
  }, [onClose]);

  useEffect(() => {
    if (stage !== 'downloading') return;
    const timer = window.setInterval(() => {
      setProgress((current) => {
        const next = Math.min(100, current + 4 + Math.round(Math.random() * 7));
        if (next === 100) {
          window.clearInterval(timer);
          window.setTimeout(() => { setStage('complete'); playSuccess(); }, 250);
        }
        return next;
      });
    }, 110);
    return () => window.clearInterval(timer);
  }, [stage]);

  const install = () => {
    setInstalled(true);
    setDraggingApp(false);
    playDrop();
  };

  const dropInstall = (event: DragEvent<HTMLDivElement>) => {
    event.preventDefault();
    install();
  };

  const copyKey = async () => {
    if (!licenseKey) return;
    try { await navigator.clipboard.writeText(licenseKey); } catch { /* Clipboard may be unavailable in an insecure preview. */ }
    setCopied(true);
    playSuccess();
    window.setTimeout(() => setCopied(false), 1800);
  };

  return (
    <div className="fixed inset-0 z-[100] flex items-center justify-center overflow-y-auto bg-black/75 p-4 backdrop-blur-md" onMouseDown={(event) => { if (event.target === event.currentTarget) onClose(); }}>
      <div role="dialog" aria-modal="true" aria-labelledby="download-title" className="modal-in glass relative my-auto w-full max-w-[560px] overflow-hidden rounded-[30px] bg-[#111114]/95 shadow-[0_40px_120px_rgba(0,0,0,0.75)]">
        <div className="absolute -right-20 -top-20 h-64 w-64 rounded-full bg-lime/[0.08] blur-[80px]" />
        <div className="relative flex items-center justify-between border-b border-white/[0.07] px-6 py-5 sm:px-7"><div className="flex items-center gap-3"><span className="flex h-9 w-9 items-center justify-center rounded-xl bg-lime text-black"><Droplet size={18} fill="currentColor" /></span><div><p id="download-title" className="text-sm font-semibold">{stage === 'complete' ? 'Install Droppy' : plan === 'lifetime' ? 'Get Droppy for life' : 'Start your free trial'}</p><p className="mt-0.5 text-[10px] text-white/30">macOS 13+ · Apple Silicon & Intel</p></div></div><button ref={closeRef} onClick={onClose} className="icon-button" aria-label="Close download dialog"><X size={17} /></button></div>

        {stage !== 'complete' ? (
          <div className="relative p-6 sm:p-8">
            <div className="rounded-2xl border border-white/[0.07] bg-white/[0.025] p-4"><div className="flex items-center justify-between"><div className="flex items-center gap-3"><div className="flex h-11 w-11 items-center justify-center rounded-xl bg-gradient-to-br from-lime to-[#8bbd36] text-black shadow-lg"><Droplet size={21} fill="currentColor" /></div><div><p className="text-xs font-medium">Droppy 1.0</p><p className="mt-1 text-[9px] text-white/30">Universal DMG · 8.4 MB</p></div></div><span className={`rounded-full px-2.5 py-1 text-[9px] ${plan === 'lifetime' ? 'bg-lime/10 text-lime' : 'bg-white/[0.06] text-white/45'}`}>{plan === 'lifetime' ? '$14.99 lifetime' : '3 days free'}</span></div></div>

            <div className="my-6 space-y-3">{['All features unlocked', 'No account required', plan === 'lifetime' ? 'Demo license key included' : 'No credit card required'].map((item) => <div key={item} className="flex items-center gap-2.5 text-xs text-white/50"><Check size={14} className="text-lime" />{item}</div>)}</div>

            {stage === 'downloading' && <div className="mb-5"><div className="mb-2 flex justify-between text-[10px]"><span className="flex items-center gap-2 text-white/45"><Loader2 size={12} className="animate-spin" /> Simulating secure download…</span><span className="font-mono text-lime">{progress}%</span></div><div className="h-1.5 overflow-hidden rounded-full bg-white/[0.06]"><div className="h-full rounded-full bg-lime transition-all duration-150" style={{ width: `${progress}%` }} /></div></div>}

            <button disabled={stage === 'downloading'} onClick={() => { setStage('downloading'); playPop(); }} className="button-primary w-full !py-3.5 disabled:cursor-wait disabled:opacity-60">{stage === 'downloading' ? 'Preparing your DMG…' : 'Simulate DMG download'}{stage === 'ready' && <ArrowDownToLine size={16} />}</button>
            <p className="mt-4 flex items-center justify-center gap-1.5 text-center text-[9px] leading-4 text-white/25"><ShieldCheck size={11} /> Interactive product demo. No file is downloaded to your Mac.</p>
          </div>
        ) : (
          <div className="relative p-6 sm:p-8">
            {!installed ? (
              <>
                <div className="mb-5 flex items-center justify-between"><div><p className="text-xs font-medium text-white/70">Droppy.dmg</p><p className="mt-1 text-[10px] text-white/30">Drag Droppy into Applications to install</p></div><span className="flex items-center gap-1.5 text-[9px] text-lime/60"><CheckCircle2 size={12} /> Verified</span></div>
                <div className="relative flex min-h-[210px] items-center justify-center gap-10 overflow-hidden rounded-2xl border border-white/[0.07] bg-[radial-gradient(circle_at_50%_0%,rgba(199,244,100,0.06),transparent_55%),rgba(255,255,255,0.02)] px-8 sm:gap-20">
                  <button draggable onDragStart={() => setDraggingApp(true)} onDragEnd={() => setDraggingApp(false)} onClick={install} className={`group flex cursor-grab flex-col items-center gap-3 active:cursor-grabbing ${draggingApp ? 'opacity-40' : ''}`} aria-label="Install Droppy"><span className="flex h-20 w-20 items-center justify-center rounded-[22px] bg-gradient-to-br from-lime to-[#88b837] text-black shadow-[0_16px_35px_rgba(199,244,100,0.15)] transition group-hover:-translate-y-1"><Droplet size={38} fill="currentColor" /></span><span className="text-[11px] text-white/70">Droppy</span></button>
                  <ArrowRight size={24} className="text-white/20" />
                  <div onDragOver={(event) => event.preventDefault()} onDrop={dropInstall} className={`flex flex-col items-center gap-3 rounded-2xl p-2 transition ${draggingApp ? 'scale-105 bg-lime/[0.07]' : ''}`}><span className="flex h-20 w-20 items-center justify-center rounded-[22px] border border-white/10 bg-gradient-to-br from-[#5fa8ee] to-[#27639f] text-white shadow-lg"><Folder size={39} fill="currentColor" className="text-white/80" /></span><span className="text-[11px] text-white/70">Applications</span></div>
                </div>
                <p className="mt-3 text-center text-[9px] text-white/25">Tip: you can also click the Droppy icon in this simulator.</p>
              </>
            ) : (
              <div className="text-center"><span className="mx-auto flex h-16 w-16 items-center justify-center rounded-full bg-lime/10 text-lime"><CheckCircle2 size={30} /></span><h3 className="mt-5 text-2xl font-semibold tracking-[-0.04em]">Welcome to Droppy.</h3><p className="mx-auto mt-2 max-w-sm text-xs leading-5 text-white/40">Installation simulated successfully. {plan === 'trial' ? 'Your 3-day trial is ready.' : 'Generate your demo license below.'}</p>
                {plan === 'lifetime' && <div className="mt-6 rounded-2xl border border-white/[0.08] bg-black/20 p-4 text-left"><div className="flex items-center gap-2 text-[10px] text-white/45"><KeyRound size={13} className="text-lime" /> Lifetime license key</div>{licenseKey ? <button onClick={copyKey} className="mt-3 flex w-full items-center justify-between rounded-xl border border-lime/15 bg-lime/[0.05] px-3 py-3 font-mono text-[11px] text-lime transition hover:bg-lime/[0.09]"><span>{licenseKey}</span>{copied ? <Check size={14} /> : <Copy size={14} />}</button> : <button onClick={() => { setLicenseKey(createKey()); playSuccess(); }} className="button-secondary mt-3 w-full !py-2.5 !text-[11px]"><KeyRound size={13} /> Generate demo license</button>}<p className="mt-2 text-[8px] text-white/20">For demonstration only; not a valid commercial license.</p></div>}
                <button onClick={() => { playPop(); onClose(); document.getElementById('simulator')?.scrollIntoView({ behavior: 'smooth' }); }} className="button-primary mt-6 w-full">{plan === 'trial' ? 'Try the interactive demo' : 'Continue to Droppy'}<ArrowRight size={15} /></button>
              </div>
            )}
            {!installed && <div className="mt-6 grid grid-cols-3 gap-2">{[{ icon: Laptop, text: 'Open DMG' }, { icon: ArrowDownToLine, text: 'Drag to install' }, { icon: LockKeyhole, text: 'Open & enjoy' }].map(({ icon: Icon, text }, index) => <div key={text} className="flex items-center justify-center gap-1.5 text-[8px] text-white/25"><Icon size={10} /><span>{index + 1}. {text}</span></div>)}</div>}
          </div>
        )}
      </div>
    </div>
  );
}
