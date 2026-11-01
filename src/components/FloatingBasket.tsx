import { useCallback, useEffect, useRef, useState } from 'react';
import type { ChangeEvent, DragEvent } from 'react';
import { ArrowDownToLine, File, FileImage, MousePointer2, Plus, ShoppingBasket, Trash2, X } from 'lucide-react';
import { playDrop, playPop } from '../utils/sound';

interface BasketFile {
  id: string;
  name: string;
  size: string;
  image: boolean;
}

interface Position {
  x: number;
  y: number;
}

interface Movement extends Position {
  time: number;
  direction: number;
}

const formatSize = (bytes: number) => bytes > 1024 * 1024 ? `${(bytes / 1024 / 1024).toFixed(1)} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`;

export default function FloatingBasket() {
  const [open, setOpen] = useState(false);
  const [position, setPosition] = useState<Position>({ x: 24, y: 160 });
  const [files, setFiles] = useState<BasketFile[]>([]);
  const [dragging, setDragging] = useState(false);
  const [shakeHint, setShakeHint] = useState(false);
  const inputRef = useRef<HTMLInputElement>(null);
  const movementRef = useRef<Movement>({ x: 0, y: 0, time: 0, direction: 0 });
  const reversalsRef = useRef(0);
  const reversalStartRef = useRef(0);
  const lastSummonRef = useRef(0);

  const summon = useCallback((x: number, y: number) => {
    const panelWidth = Math.min(330, window.innerWidth - 32);
    const left = window.innerWidth < 640 ? 16 : Math.min(window.innerWidth - panelWidth - 20, Math.max(20, x + 28));
    const top = Math.min(window.innerHeight - 385, Math.max(90, y - 90));
    setPosition({ x: left, y: top });
    setOpen(true);
    playPop();
  }, []);

  useEffect(() => {
    const onMouseMove = (event: MouseEvent) => {
      if (open || event.clientY < 100) return;
      const now = performance.now();
      const previous = movementRef.current;
      const dx = event.clientX - previous.x;
      const elapsed = now - previous.time;
      const direction = Math.sign(dx);

      if (Math.abs(dx) > 18 && elapsed < 180 && direction !== 0) {
        if (previous.direction !== 0 && direction !== previous.direction) {
          if (now - reversalStartRef.current > 950) reversalsRef.current = 0;
          if (reversalsRef.current === 0) reversalStartRef.current = now;
          reversalsRef.current += 1;
          if (reversalsRef.current >= 3 && now - lastSummonRef.current > 4000) {
            lastSummonRef.current = now;
            reversalsRef.current = 0;
            summon(event.clientX, event.clientY);
          }
        }
        movementRef.current = { x: event.clientX, y: event.clientY, time: now, direction };
      } else if (elapsed > 250) {
        movementRef.current = { x: event.clientX, y: event.clientY, time: now, direction: 0 };
      }
    };
    const onKeyDown = (event: KeyboardEvent) => {
      const target = event.target as HTMLElement;
      if (event.key === 'Escape') setOpen(false);
      if (event.key.toLowerCase() === 'b' && !['INPUT', 'TEXTAREA'].includes(target.tagName) && !event.metaKey && !event.ctrlKey) {
        summon(window.innerWidth - 390, window.innerHeight - 190);
      }
    };
    window.addEventListener('mousemove', onMouseMove, { passive: true });
    window.addEventListener('keydown', onKeyDown);
    return () => {
      window.removeEventListener('mousemove', onMouseMove);
      window.removeEventListener('keydown', onKeyDown);
    };
  }, [open, summon]);

  const addFiles = (incoming: File[]) => {
    if (!incoming.length) return;
    setFiles((current) => [
      ...incoming.map((file) => ({ id: crypto.randomUUID(), name: file.name, size: formatSize(file.size), image: file.type.startsWith('image/') })),
      ...current,
    ]);
    setDragging(false);
    playDrop();
  };

  const onDrop = (event: DragEvent<HTMLDivElement>) => {
    event.preventDefault();
    event.stopPropagation();
    addFiles(Array.from(event.dataTransfer.files));
  };

  const onInput = (event: ChangeEvent<HTMLInputElement>) => {
    addFiles(Array.from(event.target.files ?? []));
    event.target.value = '';
  };

  return (
    <>
      {!open && (
        <div className="fixed bottom-5 right-5 z-40 flex items-center gap-2 sm:bottom-7 sm:right-7">
          {shakeHint && <div className="hidden rounded-full border border-white/10 bg-[#161619]/90 px-3 py-2 text-[10px] text-white/50 shadow-xl backdrop-blur-xl sm:block">Shake your cursor, or press B</div>}
          <button
            onClick={() => summon(window.innerWidth - 390, window.innerHeight - 190)}
            onMouseEnter={() => setShakeHint(true)}
            onMouseLeave={() => setShakeHint(false)}
            className="group flex h-12 items-center gap-2 rounded-full border border-lime/20 bg-[#171a12]/90 px-4 text-xs font-medium text-lime shadow-[0_12px_40px_rgba(0,0,0,0.45)] backdrop-blur-xl transition hover:-translate-y-1 hover:bg-lime hover:text-black"
            aria-label="Summon floating basket"
          >
            <ShoppingBasket size={18} className="transition-transform group-hover:-rotate-6" />
            <span className="hidden sm:inline">Floating basket</span>
            <kbd className="hidden rounded border border-current/20 px-1.5 py-0.5 text-[9px] opacity-50 sm:inline">B</kbd>
          </button>
        </div>
      )}

      {open && (
        <div
          className="basket-in glass fixed z-[60] w-[calc(100%-32px)] max-w-[330px] rounded-[26px] bg-[#111114]/95 p-4 shadow-[0_30px_100px_rgba(0,0,0,0.7)]"
          style={{ left: position.x, top: position.y }}
          onDragOver={(event) => { event.preventDefault(); setDragging(true); }}
          onDragLeave={() => setDragging(false)}
          onDrop={onDrop}
        >
          <div className="flex items-center justify-between">
            <div className="flex items-center gap-2.5"><span className="flex h-8 w-8 items-center justify-center rounded-xl bg-lime text-black"><ShoppingBasket size={16} /></span><div><p className="text-xs font-semibold">Floating basket</p><p className="mt-0.5 text-[9px] text-white/35">Right where you need it</p></div></div>
            <button onClick={() => { setOpen(false); playPop(); }} className="icon-button !h-7 !w-7" aria-label="Close floating basket"><X size={14} /></button>
          </div>

          <div className={`mt-4 flex min-h-[116px] flex-col items-center justify-center rounded-2xl border border-dashed p-4 text-center transition ${dragging ? 'border-lime bg-lime/[0.08]' : 'border-white/10 bg-white/[0.025]'}`}>
            <ArrowDownToLine size={22} className={dragging ? 'text-lime' : 'text-white/30'} />
            <p className="mt-2 text-[11px] font-medium text-white/70">{dragging ? 'Drop it right here' : 'Drop files to stage them'}</p>
            <button onClick={() => inputRef.current?.click()} className="mt-1.5 flex items-center gap-1 text-[9px] text-white/35 transition hover:text-lime"><Plus size={10} /> or choose from your Mac</button>
            <input ref={inputRef} type="file" multiple className="hidden" onChange={onInput} />
          </div>

          {files.length > 0 && (
            <div className="mt-3 space-y-1.5">
              {files.slice(0, 3).map((file) => (
                <div key={file.id} className="group flex items-center gap-2.5 rounded-xl bg-white/[0.035] p-2">
                  <div className="flex h-8 w-8 items-center justify-center rounded-lg bg-white/[0.06] text-white/45">{file.image ? <FileImage size={15} /> : <File size={15} />}</div>
                  <div className="min-w-0 flex-1"><p className="truncate text-[10px] text-white/75">{file.name}</p><p className="mt-0.5 text-[8px] text-white/30">{file.size}</p></div>
                  <button onClick={() => setFiles((current) => current.filter((item) => item.id !== file.id))} className="text-white/20 opacity-0 transition hover:text-red-400 group-hover:opacity-100 focus:opacity-100" aria-label={`Remove ${file.name}`}><Trash2 size={12} /></button>
                </div>
              ))}
              <div className="flex items-center justify-between px-1 pt-1"><span className="text-[9px] text-white/30">{files.length} {files.length === 1 ? 'item' : 'items'} staged locally</span><button onClick={() => setFiles([])} className="text-[9px] text-white/35 hover:text-white">Clear all</button></div>
            </div>
          )}

          <div className="mt-3 flex items-center justify-center gap-1.5 text-[8px] text-white/25"><MousePointer2 size={9} /> Shake your cursor to summon it next time</div>
        </div>
      )}
    </>
  );
}
