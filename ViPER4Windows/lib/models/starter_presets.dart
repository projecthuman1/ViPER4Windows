/// Built-in presets shown on the Presets page and in the tray menu.
///
/// Each preset lists only what it changes; everything else is reset to the
/// default (off). Your output volume and limiter are kept.
class StarterPreset {
  final String name;
  final String description;
  final Map<String, dynamic> settings;

  const StarterPreset(this.name, this.description, this.settings);

  /// The full preset document, keeping [currentOutput] (masterLimiter).
  Map<String, dynamic> document(Map<String, dynamic> currentOutput) => {
    ...settings,
    'masterLimiter': currentOutput,
  };
}

// 10-band EQ: 31 62 125 250 500 1k 2k 4k 8k 16k Hz
const starterPresets = <StarterPreset>[
  StarterPreset(
    'Flat',
    'Every effect off. Your sound as it is, with only volume and limiter.',
    {},
  ),
  StarterPreset(
    'Gaming',
    'Footsteps and positional cues stand out: less rumble, more presence '
        '(2-4 kHz), and quiet sounds are lifted.',
    {
      'equalizer': {
        'enable': true,
        'bandCount': 10,
        'bands': [-3.0, -2.0, -1.0, 0.0, 0.0, 1.0, 3.0, 4.0, 2.0, 0.0],
      },
      'clarity': {'enable': true, 'mode': 0, 'gain': 100},
      'playbackGainControl': {
        'enable': true,
        'strength': 100,
        'maxGain': 200,
        'outputThreshold': 100,
      },
    },
  ),
  StarterPreset(
    'Music',
    'Warm and detailed: a gentle bass lift, clearer highs, and crossfeed for '
        'relaxed headphone listening.',
    {
      'equalizer': {
        'enable': true,
        'bandCount': 10,
        'bands': [2.0, 1.5, 0.5, 0.0, -0.5, 0.0, 0.5, 1.0, 1.5, 1.0],
      },
      'bass': {
        'enable': true,
        'mode': 0,
        'frequency': 45,
        'gain': 150,
        'antiPop': true,
      },
      'clarity': {'enable': true, 'mode': 0, 'gain': 100},
      'cure': {'enable': true, 'crossfeedPreset': 0},
    },
  ),
  StarterPreset(
    'Movies',
    'Cinema feel: virtual surround on headphones, fuller bass, clear '
        'dialogue and evened-out loud and quiet scenes.',
    {
      'headphoneSurround': {'enable': true, 'quality': 2},
      'bass': {
        'enable': true,
        'mode': 0,
        'frequency': 40,
        'gain': 180,
        'antiPop': true,
      },
      'clarity': {'enable': true, 'mode': 0, 'gain': 120},
      'playbackGainControl': {
        'enable': true,
        'strength': 100,
        'maxGain': 150,
        'outputThreshold': 100,
      },
    },
  ),
  StarterPreset(
    'Bass Boost',
    'Strong, deep bass for EDM and hip-hop. Turn the volume down a little if '
        'it distorts.',
    {
      'equalizer': {
        'enable': true,
        'bandCount': 10,
        'bands': [4.0, 3.0, 1.5, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      },
      'bass': {
        'enable': true,
        'mode': 0,
        'frequency': 40,
        'gain': 300,
        'antiPop': true,
      },
    },
  ),
  StarterPreset(
    'Voice / Podcast',
    'Speech up front: less boom, more intelligibility, and steady loudness '
        'for podcasts, videos and calls.',
    {
      'equalizer': {
        'enable': true,
        'bandCount': 10,
        'bands': [-6.0, -4.0, -2.0, 0.0, 1.0, 2.0, 3.0, 2.0, 0.0, -2.0],
      },
      'clarity': {'enable': true, 'mode': 0, 'gain': 150},
      'playbackGainControl': {
        'enable': true,
        'strength': 100,
        'maxGain': 200,
        'outputThreshold': 100,
      },
    },
  ),
];

StarterPreset? starterPresetNamed(String name) {
  for (final p in starterPresets) {
    if (p.name == name) return p;
  }
  return null;
}

/// Readable names of the effects a preset document turns on.
List<String> enabledEffects(Map<String, dynamic> doc) {
  const names = {
    'playbackGainControl': 'Gain control',
    'lufs': 'Loudness',
    'fetCompressor': 'Compressor',
    'multibandCompressor': 'Multiband compressor',
    'ddc': 'DDC',
    'spectrumExtension': 'Spectrum extension',
    'equalizer': 'Equalizer',
    'dynamicEq': 'Dynamic EQ',
    'parametricEq': 'Parametric EQ',
    'convolver': 'Convolver',
    'fieldSurround': 'Field surround',
    'diffSurround': 'Differential surround',
    'stereoImager': 'Stereo imager',
    'headphoneSurround': 'Headphone surround',
    'reverb': 'Reverb',
    'dynamicSystem': 'Dynamic system',
    'psychoacousticBass': 'Psychoacoustic bass',
    'bass': 'Bass',
    'bassMono': 'Mono bass',
    'clarity': 'Clarity',
    'cure': 'Crossfeed',
    'tubeSimulator': 'Tube',
    'analogX': 'AnalogX',
    'speakerCorrection': 'Speaker correction',
  };
  final out = <String>[];
  names.forEach((key, label) {
    final v = doc[key];
    if (v is Map && v['enable'] == true) out.add(label);
  });
  return out;
}
