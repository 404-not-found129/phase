import 'package:fardriver/fardriver.dart';

/// How a preset is described on a particular bike.
///
/// The presets are recipes over a reference tune. On a bike that reached
/// Phase already tuned, that reference is the other app's tune, and calling
/// it "stock" would be wrong.
({String name, String tagline, String description}) presetText(Preset p, {required bool oldTune}) {
  if (!oldTune) return (name: p.name, tagline: p.tagline, description: p.description);
  return switch (p.id) {
    'stock' => (
        name: 'Old tune',
        tagline: 'As the other app left it',
        description: 'Puts every setting Phase can change back to the tune it found on the bike.',
      ),
    'learner' => (
        name: p.name,
        tagline: p.tagline,
        description: 'For a first-time or younger rider. About 60% of the old tune\'s power, a soft throttle and every mode capped at 70% of its old speed.',
      ),
    'trail' => (
        name: p.name,
        tagline: p.tagline,
        description: 'The old tune\'s power with a linear, progressive throttle and calmer lower modes, so the rear tyre is easier to keep hooked up.',
      ),
    'street' => (
        name: p.name,
        tagline: p.tagline,
        description: 'The old tune\'s power and speeds with the Sport throttle character and a quicker pickup.',
      ),
    _ => (name: p.name, tagline: p.tagline, description: p.description),
  };
}
