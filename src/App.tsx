import { useState } from 'react';
import Navbar from './components/Navbar';
import Hero from './components/Hero';
import InteractiveNotch from './components/InteractiveNotch';
import FloatingBasket from './components/FloatingBasket';
import BentoFeatures from './components/BentoFeatures';
import WorkflowComparison from './components/WorkflowComparison';
import DropletShowcase from './components/DropletShowcase';
import Pricing from './components/Pricing';
import FAQ from './components/FAQ';
import Footer from './components/Footer';
import DownloadModal from './components/DownloadModal';

export type DownloadPlan = 'trial' | 'lifetime';

function App() {
  const [downloadPlan, setDownloadPlan] = useState<DownloadPlan | null>(null);

  const openSimulator = () => {
    document.getElementById('simulator')?.scrollIntoView({ behavior: 'smooth', block: 'start' });
  };

  return (
    <div className="relative min-h-screen overflow-hidden bg-ink">
      <div className="grid-noise pointer-events-none absolute inset-x-0 top-0 h-[900px]" />
      <Navbar onDownload={() => setDownloadPlan('trial')} />
      <main>
        <Hero onDownload={() => setDownloadPlan('trial')} onSimulator={openSimulator} />
        <InteractiveNotch />
        <BentoFeatures />
        <WorkflowComparison />
        <DropletShowcase />
        <Pricing onDownload={setDownloadPlan} />
        <FAQ />
      </main>
      <Footer onDownload={() => setDownloadPlan('trial')} />
      <FloatingBasket />
      {downloadPlan && (
        <DownloadModal plan={downloadPlan} onClose={() => setDownloadPlan(null)} />
      )}
    </div>
  );
}

export default App;
