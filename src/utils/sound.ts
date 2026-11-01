let audioContext: AudioContext | null = null;
let soundEnabled = true;

const getContext = (): AudioContext => {
  if (!audioContext) {
    audioContext = new AudioContext();
  }
  return audioContext;
};

const withAudio = (schedule: (context: AudioContext, start: number) => void): void => {
  if (!soundEnabled) return;
  const context = getContext();
  const start = context.currentTime + 0.005;
  if (context.state === 'suspended') {
    void context.resume().then(() => schedule(context, context.currentTime + 0.005));
    return;
  }
  schedule(context, start);
};

const tone = (
  context: AudioContext,
  start: number,
  frequency: number,
  endFrequency: number,
  duration: number,
  volume: number,
  type: OscillatorType = 'sine',
): void => {
  const oscillator = context.createOscillator();
  const gain = context.createGain();
  oscillator.type = type;
  oscillator.frequency.setValueAtTime(frequency, start);
  oscillator.frequency.exponentialRampToValueAtTime(Math.max(endFrequency, 1), start + duration);
  gain.gain.setValueAtTime(0.0001, start);
  gain.gain.exponentialRampToValueAtTime(volume, start + 0.008);
  gain.gain.exponentialRampToValueAtTime(0.0001, start + duration);
  oscillator.connect(gain);
  gain.connect(context.destination);
  oscillator.start(start);
  oscillator.stop(start + duration + 0.02);
};

export const playPop = (): void => {
  withAudio((context, start) => {
    tone(context, start, 420, 760, 0.075, 0.045, 'sine');
    tone(context, start, 840, 1120, 0.045, 0.012, 'triangle');
  });
};

export const playDrop = (): void => {
  withAudio((context, start) => {
    tone(context, start, 210, 62, 0.2, 0.12, 'sine');
    tone(context, start, 95, 48, 0.26, 0.06, 'triangle');
  });
};

export const playSuccess = (): void => {
  withAudio((context, start) => {
    [523.25, 659.25, 783.99].forEach((frequency, index) => {
      tone(context, start + index * 0.075, frequency, frequency * 1.01, 0.24, 0.045, 'sine');
    });
  });
};

export const setSoundEnabled = (enabled: boolean): void => {
  soundEnabled = enabled;
  if (!enabled && audioContext?.state === 'running') {
    void audioContext.suspend();
  }
};

export const isSoundEnabled = (): boolean => soundEnabled;
