import { useEffect, useState } from 'react';
import { ArrowDownToLine, Droplet, Menu, Volume2, VolumeX, X } from 'lucide-react';
import { isSoundEnabled, playPop, setSoundEnabled } from '../utils/sound';

interface NavbarProps {
  onDownload: () => void;
}

const links = [
  { label: 'Features', href: '#features' },
  { label: 'Workflow', href: '#workflow' },
  { label: 'Droplets', href: '#droplets' },
  { label: 'Pricing', href: '#pricing' },
];

export default function Navbar({ onDownload }: NavbarProps) {
  const [soundOn, setSoundOn] = useState(isSoundEnabled());
  const [menuOpen, setMenuOpen] = useState(false);
  const [scrolled, setScrolled] = useState(false);

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 24);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  const toggleSound = () => {
    const next = !soundOn;
    setSoundEnabled(next);
    setSoundOn(next);
    if (next) playPop();
  };

  return (
    <header className={`fixed inset-x-0 top-0 z-50 transition-all duration-500 ${scrolled ? 'py-3' : 'py-5'}`}>
      <nav className={`page-shell flex items-center justify-between rounded-full transition-all duration-500 ${scrolled || menuOpen ? 'glass px-4 py-2.5 sm:px-5' : 'border border-transparent px-1 py-2'}`} aria-label="Main navigation">
        <a href="#top" className="group flex items-center gap-2.5" aria-label="Droppy home">
          <span className="flex h-8 w-8 items-center justify-center rounded-[10px] bg-lime text-ink shadow-[0_0_24px_rgba(199,244,100,0.15)] transition-transform group-hover:-rotate-6">
            <Droplet size={18} fill="currentColor" strokeWidth={1.5} />
          </span>
          <span className="text-[19px] font-semibold tracking-[-0.04em]">droppy</span>
        </a>

        <div className="absolute left-1/2 hidden -translate-x-1/2 items-center gap-7 lg:flex">
          {links.map((link) => (
            <a key={link.href} href={link.href} onClick={() => playPop()} className="text-[13px] font-medium text-white/50 transition hover:text-white">
              {link.label}
            </a>
          ))}
        </div>

        <div className="flex items-center gap-2">
          <button onClick={toggleSound} className="icon-button" aria-label={soundOn ? 'Mute interface sounds' : 'Enable interface sounds'} title={soundOn ? 'Sound on' : 'Sound off'}>
            {soundOn ? <Volume2 size={16} /> : <VolumeX size={16} />}
          </button>
          <button onClick={onDownload} className="button-primary hidden !px-4 !py-2.5 sm:inline-flex">
            <ArrowDownToLine size={15} />
            Download
          </button>
          <button onClick={() => setMenuOpen((open) => !open)} className="icon-button lg:hidden" aria-expanded={menuOpen} aria-label="Toggle navigation menu">
            {menuOpen ? <X size={18} /> : <Menu size={18} />}
          </button>
        </div>
      </nav>

      <div className={`page-shell grid transition-all duration-300 lg:hidden ${menuOpen ? 'mt-2 grid-rows-[1fr] opacity-100' : 'pointer-events-none grid-rows-[0fr] opacity-0'}`}>
        <div className="overflow-hidden">
          <div className="glass flex flex-col rounded-3xl p-3">
            {links.map((link) => (
              <a key={link.href} href={link.href} onClick={() => { setMenuOpen(false); playPop(); }} className="rounded-2xl px-4 py-3 text-sm text-white/70 transition hover:bg-white/5 hover:text-white">
                {link.label}
              </a>
            ))}
            <button onClick={() => { setMenuOpen(false); onDownload(); }} className="button-primary mt-2 sm:hidden">
              <ArrowDownToLine size={16} /> Download free trial
            </button>
          </div>
        </div>
      </div>
    </header>
  );
}
