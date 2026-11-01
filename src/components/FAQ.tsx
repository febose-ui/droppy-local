import { useState } from 'react';
import { MessageCircle, Plus } from 'lucide-react';
import { playPop } from '../utils/sound';

const questions = [
  { question: 'My Mac doesn’t have a notch. Will Droppy work?', answer: 'Absolutely. On notchless Macs, Droppy creates a discreet drop zone at the top center of your display. It looks and behaves just like the notch experience, without covering your menu bar. The Floating Basket works on every supported Mac, too.' },
  { question: 'What about external monitors and multiple displays?', answer: 'Droppy works across built-in and external displays. You can keep the shelf on your primary screen, summon the Floating Basket on any display, and move between screens without losing your staged files.' },
  { question: 'Does my clipboard or file data leave my Mac?', answer: 'No. Clipboard history, OCR, file conversion, and compression run locally. Droppy has no analytics SDK and does not upload your files. Cloud links are only created when you explicitly choose that action and connect a provider.' },
  { question: 'Can Droppy see passwords I copy?', answer: 'Droppy recognizes and filters sensitive clipboard activity from password managers including 1Password and Bitwarden. Those clips are not added to history. You can also pause clipboard recording or exclude any app at any time.' },
  { question: 'Which Macs and macOS versions are supported?', answer: 'Droppy runs natively on Apple Silicon and Intel Macs with macOS 13 Ventura or later. It is a universal binary, typically uses less than 15 MB of memory, and does not require Rosetta.' },
  { question: 'What happens when my trial ends?', answer: 'Your shelf and settings stay exactly where you left them, but Droppy’s active features pause. Purchase the $14.99 lifetime license to pick up where you left off. There is no automatic charge and nothing to cancel.' },
];

export default function FAQ() {
  const [openIndex, setOpenIndex] = useState<number | null>(0);

  return (
    <section id="faq" className="py-24 sm:py-32">
      <div className="page-shell">
        <div className="grid gap-12 lg:grid-cols-[0.7fr_1.3fr] lg:gap-20">
          <div><div className="eyebrow mb-5"><MessageCircle size={12} className="text-lavender" /> Good questions</div><h2 className="section-title">A few things<br />you might be<br /><span className="text-white/30">wondering.</span></h2><p className="mt-6 max-w-xs text-sm leading-6 text-white/40">Still curious? Send a note to <a href="mailto:hello@getdroppy.app" className="text-white/70 underline decoration-white/20 underline-offset-4 transition hover:text-lime">hello@getdroppy.app</a>.</p></div>
          <div className="divide-y divide-white/[0.08] border-y border-white/[0.08]">
            {questions.map((item, index) => {
              const open = openIndex === index;
              return <div key={item.question}><button onClick={() => { setOpenIndex(open ? null : index); playPop(); }} className="flex w-full items-center justify-between gap-6 py-6 text-left" aria-expanded={open}><span className={`text-[15px] font-medium leading-6 transition sm:text-base ${open ? 'text-white' : 'text-white/65'}`}>{item.question}</span><span className={`flex h-8 w-8 shrink-0 items-center justify-center rounded-full border transition duration-300 ${open ? 'rotate-45 border-lime/20 bg-lime/10 text-lime' : 'border-white/10 text-white/35'}`}><Plus size={15} /></span></button><div className={`accordion-grid ${open ? 'open' : ''}`}><div><p className="max-w-2xl pb-7 pr-10 text-sm leading-7 text-white/40">{item.answer}</p></div></div></div>;
            })}
          </div>
        </div>
      </div>
    </section>
  );
}
