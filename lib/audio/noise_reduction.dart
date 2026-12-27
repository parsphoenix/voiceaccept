import 'dart:math' as math;
import 'dart:typed_data';

/// Lightweight on-device noise reduction for noisy environments (v1.6.0).
///
/// Pure Dart, deterministic and unit-testable — designed for 16 kHz mono PCM
/// before speech recognition (café / street / car):
///
///  1. **Rumble high-pass** (~90 Hz, first-order) removes low-frequency
///     traffic/AC rumble that carries no speech information.
///  2. **Stationary spectral subtraction** with a 512-point Hann-window STFT
///     (75 % overlap, overlap-add): the noise magnitude spectrum is estimated
///     per bin as a low percentile (20th) of the whole clip, then each frame's
///     gain is `sqrt(max(floor², 1 − α·noise² / power))`. Stationary noise
///     (hiss, fan, street rumble) drops sharply while speech harmonics that
///     stand above the noise floor pass almost unchanged.
///
/// This is deliberately *not* a neural denoiser: it cannot separate a second
/// competing voice. It is a toggleable pre-pass; the original audio is never
/// modified and recording playback still uses the original file.
class NoiseReducer {
  NoiseReducer._();

  static const int fftSize = 512;
  static const int hopSize = 128; // 75 % overlap
  static const double oversubtraction = 2.0;
  static const double spectralFloor = 0.08;
  static const double highPassHz = 90.0;

  /// Fraction of the quietest frames used to estimate the stationary noise
  /// spectrum (speech has pauses, so these frames contain noise only).
  static const double quietFrameFraction = 0.30;

  static double rms(Float32List samples) {
    if (samples.isEmpty) return 0;
    var sum = 0.0;
    for (final v in samples) {
      sum += v * v;
    }
    return math.sqrt(sum / samples.length);
  }

  /// First-order high-pass filter (returns a copy).
  static Float32List highPass(Float32List input, {int sampleRate = 16000, double cutoffHz = highPassHz}) {
    if (input.isEmpty) return Float32List(0);
    final rc = 1.0 / (2 * math.pi * cutoffHz);
    final dt = 1.0 / sampleRate;
    final alpha = rc / (rc + dt);
    final out = Float32List(input.length);
    var prevX = input[0];
    var prevY = 0.0;
    for (var i = 0; i < input.length; i++) {
      final x = input[i];
      final y = alpha * (prevY + x - prevX);
      out[i] = y;
      prevX = x;
      prevY = y;
    }
    return out;
  }

  /// In-place iterative radix-2 FFT (length must be a power of two).
  static void _fft(Float64List re, Float64List im, bool inverse) {
    final n = re.length;
    var j = 0;
    for (var i = 1; i < n; i++) {
      var bit = n >> 1;
      for (; (j & bit) != 0; bit >>= 1) {
        j ^= bit;
      }
      j ^= bit;
      if (i < j) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        final ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }
    for (var len = 2; len <= n; len <<= 1) {
      final ang = 2 * math.pi / len * (inverse ? 1 : -1);
      final wLenRe = math.cos(ang);
      final wLenIm = math.sin(ang);
      final half = len >> 1;
      for (var i = 0; i < n; i += len) {
        var wRe = 1.0;
        var wIm = 0.0;
        for (var k = 0; k < half; k++) {
          final uRe = re[i + k];
          final uIm = im[i + k];
          final vRe = re[i + k + half] * wRe - im[i + k + half] * wIm;
          final vIm = re[i + k + half] * wIm + im[i + k + half] * wRe;
          re[i + k] = uRe + vRe;
          im[i + k] = uIm + vIm;
          re[i + k + half] = uRe - vRe;
          im[i + k + half] = uIm - vIm;
          final nextRe = wRe * wLenRe - wIm * wLenIm;
          wIm = wRe * wLenIm + wIm * wLenRe;
          wRe = nextRe;
        }
      }
    }
    if (inverse) {
      for (var i = 0; i < n; i++) {
        re[i] /= n;
        im[i] /= n;
      }
    }
  }

  static double _gainFor(double mag, double noiseMag) {
    final power = mag * mag;
    final noisePower = noiseMag * noiseMag;
    if (noisePower <= 0) return 1.0;
    if (power <= 1e-12) return spectralFloor;
    final ratio = 1.0 - oversubtraction * noisePower / power;
    if (ratio <= spectralFloor * spectralFloor) return spectralFloor;
    return math.sqrt(ratio.clamp(0.0, 1.0));
  }

  /// Returns a denoised copy of [samples]; the input is never modified.
  static Float32List process(Float32List samples, {int sampleRate = 16000}) {
    if (samples.length < fftSize) {
      return highPass(samples, sampleRate: sampleRate);
    }
    final hp = highPass(samples, sampleRate: sampleRate);
    final n = hp.length;
    final window = Float64List(fftSize);
    for (var i = 0; i < fftSize; i++) {
      window[i] = 0.5 * (1 - math.cos(2 * math.pi * i / fftSize));
    }
    final frameCount = ((n - fftSize) ~/ hopSize) + 1;
    final bins = fftSize ~/ 2 + 1;

    // Pass 1: per-frame magnitudes for the stationary noise estimate.
    final magnitudes = List<Float64List>.generate(frameCount, (_) => Float64List(bins), growable: false);
    final re = Float64List(fftSize);
    final im = Float64List(fftSize);
    for (var f = 0; f < frameCount; f++) {
      final start = f * hopSize;
      for (var i = 0; i < fftSize; i++) {
        re[i] = hp[start + i] * window[i];
        im[i] = 0;
      }
      _fft(re, im, false);
      final mag = magnitudes[f];
      for (var b = 0; b < bins; b++) {
        mag[b] = math.sqrt(re[b] * re[b] + im[b] * im[b]);
      }
    }

    // Noise magnitude per bin: mean magnitude over the quietest frames
    // (lowest frame energy) — speech pauses carry only the stationary noise.
    final energies = List<double>.filled(frameCount, 0);
    for (var f = 0; f < frameCount; f++) {
      var e = 0.0;
      final mag = magnitudes[f];
      for (var b = 0; b < bins; b++) {
        e += mag[b] * mag[b];
      }
      energies[f] = e;
    }
    final order = List<int>.generate(frameCount, (f) => f)..sort((a, b) => energies[a].compareTo(energies[b]));
    final quietCount = math.max(1, (frameCount * quietFrameFraction).floor());
    final noiseMag = Float64List(bins);
    for (var b = 0; b < bins; b++) {
      var sum = 0.0;
      for (var q = 0; q < quietCount; q++) {
        sum += magnitudes[order[q]][b];
      }
      noiseMag[b] = (sum / quietCount) * 1.3;
    }

    // Pass 2: subtract and overlap-add.
    final out = Float64List(n);
    final norm = Float64List(n);
    for (var f = 0; f < frameCount; f++) {
      final start = f * hopSize;
      for (var i = 0; i < fftSize; i++) {
        re[i] = hp[start + i] * window[i];
        im[i] = 0;
      }
      _fft(re, im, false);
      for (var b = 0; b < bins; b++) {
        final mag = math.sqrt(re[b] * re[b] + im[b] * im[b]);
        final g = _gainFor(mag, noiseMag[b]);
        re[b] *= g;
        im[b] *= g;
      }
      // Mirror the conjugate bins so the inverse FFT stays real.
      for (var b = 1; b < bins - 1; b++) {
        final b2 = fftSize - b;
        re[b2] = re[b];
        im[b2] = -im[b];
      }
      im[0] = 0;
      if (fftSize.isEven) im[fftSize ~/ 2] = 0;
      _fft(re, im, true);
      for (var i = 0; i < fftSize; i++) {
        final idx = start + i;
        if (idx >= n) break;
        final w = window[i];
        out[idx] += re[i] * w;
        norm[idx] += w * w;
      }
    }
    final result = Float32List(n);
    for (var i = 0; i < n; i++) {
      result[i] = (norm[i] > 1e-6 ? out[i] / norm[i] : 0.0).clamp(-1.0, 1.0).toDouble();
    }
    return result;
  }
}
