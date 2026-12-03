import 'package:fluent_ui/fluent_ui.dart';

/// One-line explanations shown under each effect's name.
/// Keys are the effect ids used by [effectDescription].
const Map<String, String> _en = {
  'firEqualizer':
      'Boosts or cuts frequency bands to shape the overall tone. Left bands are bass, right bands are treble.',
  'dynamicEq':
      'An EQ that only acts when a band gets louder than its threshold, e.g. tames boomy bass or harsh highs only when they happen.',
  'viperBass':
      'Adds deep, punchy bass below the chosen frequency. Natural is subtle, Pure Bass is cleaner and stronger, Subwoofer adds deep rumble.',
  'viperBassMono':
      'Bass boost that folds the low end to mono, so the bass sits in the centre and sounds tighter, like a single subwoofer.',
  'psychoBass':
      'Makes bass sound fuller on small speakers and earbuds by adding harmonics your ear hears as low notes, without pushing more real low end.',
  'viperClarity':
      'Brings out detail and vocals in the mids and highs. Natural is gentle, OZone is brighter, XHiFi is the strongest.',
  'spectrumExtension':
      'Restores high frequencies lost in compressed audio (MP3, streaming, voice chat) for more air and sparkle.',
  'tubeSimulator': 'Adds the soft, warm saturation of a vacuum tube amplifier.',
  'analogX':
      'Analog-style warmth: gentle harmonic saturation like tape or analog gear. Mild, Medium or Strong.',
  'fieldSurround':
      'Widens the stereo image and adds depth so the sound feels more spacious. Mid Image sets how strongly the centre (vocals) is kept.',
  'differentialSurround':
      'Makes sound wider by delaying one channel slightly against the other. Short delays widen, long ones start to sound like an echo.',
  'headphoneSurroundPlus':
      'Virtual surround for headphones: sound seems to come from around you instead of inside your head. Higher levels are stronger. Good for games and movies.',
  'reverberation':
      'Adds room echo, from a small room to a large hall. Wet is the echo level, Dry is the original sound.',
  'stereoImager':
      'Sets stereo width separately for lows, mids and highs, e.g. keep bass centred and widen the highs.',
  'auditorySystemProtection':
      'Headphone crossfeed: blends a little of each side into the other, like listening to speakers. Less fatigue on long sessions.',
  'dynamicSystem':
      'Headphone tuning presets that reshape bass and stereo for different headphone types. Strength sets how much is applied.',
  'fetCompressor':
      'Evens out loud and quiet parts: sound above the threshold is turned down by the ratio. Makes quiet details like footsteps easier to hear.',
  'multibandCompressor':
      'A compressor split into 5 frequency bands, so loud bass can be controlled without squashing vocals or highs.',
  'playbackGainControl':
      'Automatic volume: raises quiet audio and lowers loud audio so everything plays at a similar level.',
  'lufsTargeting':
      'Keeps loudness near a target level (LUFS) across songs and videos, so you don\'t have to keep changing the volume.',
  'speakerOptimization':
      'Tunes the sound for built-in laptop or small speakers. Use it for speakers only, not headphones.',
  'viperDdc':
      'Device correction: applies a .vdc profile that evens out the frequency response of your specific headphones or earphones.',
  'convolver':
      'Applies an impulse response (WAV/IRS file) to reproduce the sound of a room, speaker or headphone.',
};

const Map<String, String> _zhCN = {
  'firEqualizer': '提升或衰减各频段来调整整体音色。左侧频段是低音，右侧频段是高音。',
  'dynamicEq': '只在某个频段超过阈值时才起作用的均衡器，例如只在出现时压制轰鸣的低音或刺耳的高音。',
  'viperBass': '在所选频率以下加入深沉有力的低音。自然较柔和，纯净低音更干净更强，超重低音加入深沉的震感。',
  'viperBassMono': '把低频合并为单声道的低音增强，让低音集中在中间、更紧实，像一个低音炮。',
  'psychoBass': '通过加入人耳会听成低音的谐波，让小音箱和耳塞的低音更饱满，而不需要真正加大低频。',
  'viperClarity': '突出中高频的细节和人声。自然较柔和，OZone 更明亮，XHiFi 最强。',
  'spectrumExtension': '恢复压缩音频（MP3、流媒体、语音聊天）丢失的高频，让声音更通透。',
  'tubeSimulator': '加入真空管放大器那种柔和温暖的饱和感。',
  'analogX': '模拟风格的温暖感：像磁带或模拟设备一样的轻度谐波饱和。可选轻度、中度、强烈。',
  'fieldSurround': '拓宽立体声声场并增加纵深，让声音更有空间感。中置影像决定中间（人声）保留的强度。',
  'differentialSurround': '让一个声道相对另一个稍微延迟，使声音更宽。短延迟让声场变宽，长延迟会开始像回声。',
  'headphoneSurroundPlus': '耳机虚拟环绕：声音好像来自你周围，而不是在脑袋里。等级越高效果越强，适合游戏和电影。',
  'reverberation': '加入房间回响，从小房间到大厅。湿声是回响音量，干声是原始声音。',
  'stereoImager': '分别设置低频、中频、高频的立体声宽度，例如让低音保持在中间、拓宽高音。',
  'auditorySystemProtection': '耳机交叉馈送：把每一侧的声音少量混入另一侧，像听音箱一样，长时间聆听更不容易疲劳。',
  'dynamicSystem': '针对不同类型耳机调整低音和立体声的耳机调音预设。强度决定应用的程度。',
  'fetCompressor': '平衡大声和小声的部分：超过阈值的声音按比率降低，让脚步声等细小声音更容易听清。',
  'multibandCompressor': '分成 5 个频段的压缩器，可以控制过大的低音而不压扁人声或高音。',
  'playbackGainControl': '自动音量：提高安静的声音、降低大声的声音，让所有内容音量接近。',
  'lufsTargeting': '让不同歌曲和视频的响度保持在目标值（LUFS）附近，不用一直调音量。',
  'speakerOptimization': '为笔记本内置扬声器或小音箱优化声音。只用于扬声器，不用于耳机。',
  'viperDdc': '设备校正：使用 .vdc 配置文件，让你这副耳机的频率响应更平坦。',
  'convolver': '使用脉冲响应（WAV/IRS 文件）重现房间、音箱或耳机的声音。',
};

const Map<String, String> _zhTW = {
  'firEqualizer': '提升或衰減各頻段來調整整體音色。左側頻段是低音，右側頻段是高音。',
  'dynamicEq': '只在某個頻段超過閾值時才作用的等化器，例如只在出現時壓制轟鳴的低音或刺耳的高音。',
  'viperBass': '在所選頻率以下加入深沉有力的低音。自然較柔和，純淨低音更乾淨更強，超重低音加入深沉的震感。',
  'viperBassMono': '把低頻合併為單聲道的低音增強，讓低音集中在中間、更紮實，像一個重低音喇叭。',
  'psychoBass': '透過加入人耳會聽成低音的諧波，讓小喇叭和耳塞的低音更飽滿，而不需要真正加大低頻。',
  'viperClarity': '突顯中高頻的細節和人聲。自然較柔和，OZone 更明亮，XHiFi 最強。',
  'spectrumExtension': '還原壓縮音訊（MP3、串流、語音聊天）流失的高頻，讓聲音更通透。',
  'tubeSimulator': '加入真空管擴大機那種柔和溫暖的飽和感。',
  'analogX': '類比風格的溫暖感：像磁帶或類比設備一樣的輕度諧波飽和。可選輕度、中度、強烈。',
  'fieldSurround': '拓寬立體聲音場並增加縱深，讓聲音更有空間感。中置影像決定中間（人聲）保留的強度。',
  'differentialSurround': '讓一個聲道相對另一個稍微延遲，使聲音更寬。短延遲讓音場變寬，長延遲會開始像回音。',
  'headphoneSurroundPlus': '耳機虛擬環繞：聲音好像來自你周圍，而不是在腦袋裡。等級越高效果越強，適合遊戲和電影。',
  'reverberation': '加入房間迴響，從小房間到大廳。濕聲是迴響音量，乾聲是原始聲音。',
  'stereoImager': '分別設定低頻、中頻、高頻的立體聲寬度，例如讓低音保持在中間、拓寬高音。',
  'auditorySystemProtection': '耳機交叉饋送：把每一側的聲音少量混入另一側，像聽喇叭一樣，長時間聆聽較不容易疲勞。',
  'dynamicSystem': '針對不同類型耳機調整低音和立體聲的耳機調音預設。強度決定套用的程度。',
  'fetCompressor': '平衡大聲和小聲的部分：超過閾值的聲音按比率降低，讓腳步聲等細小聲音更容易聽清楚。',
  'multibandCompressor': '分成 5 個頻段的壓縮器，可以控制過大的低音而不壓扁人聲或高音。',
  'playbackGainControl': '自動音量：提高安靜的聲音、降低大聲的聲音，讓所有內容音量接近。',
  'lufsTargeting': '讓不同歌曲和影片的響度保持在目標值（LUFS）附近，不用一直調音量。',
  'speakerOptimization': '為筆電內建喇叭或小喇叭最佳化聲音。只用於喇叭，不用於耳機。',
  'viperDdc': '裝置校正：使用 .vdc 設定檔，讓你這副耳機的頻率響應更平坦。',
  'convolver': '使用脈衝響應（WAV/IRS 檔案）重現房間、喇叭或耳機的聲音。',
};

/// The description for effect [key] in the app's current language.
String effectDescription(BuildContext context, String key) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode == 'zh') {
    final simplified =
        locale.countryCode == 'CN' || locale.scriptCode == 'Hans';
    return (simplified ? _zhCN : _zhTW)[key] ?? _en[key] ?? '';
  }
  return _en[key] ?? '';
}
