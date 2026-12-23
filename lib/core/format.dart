String _two(int v) => v.toString().padLeft(2, '0');

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "14 Mar 2026, 09:05"
String fmtDate(DateTime t) => '${t.day} ${_months[t.month - 1]} ${t.year}, ${_two(t.hour)}:${_two(t.minute)}';

String fmtAgo(DateTime? t, DateTime now) {
  if (t == null) return 'never connected';
  final d = now.difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays < 30) return '${d.inDays} d ago';
  return '${t.day} ${_months[t.month - 1]} ${t.year}';
}

String fmtDuration(Duration d) => '${_two(d.inMinutes)}:${_two(d.inSeconds % 60)}';

/// Digits grouped in threes with a thin space: 12 400.
String fmtInt(num v) {
  final s = v.round().abs().toString();
  final b = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('\u2009');
    b.write(s[i]);
  }
  return b.toString();
}

String fmtNum(double v, [int decimals = 1]) {
  final t = v.toStringAsFixed(decimals);
  return t == '-0' || t == '-0.0' ? t.substring(1) : t;
}

String fmtBytes(int n) => n < 1024 ? '$n B' : (n < 1048576 ? '${(n / 1024).toStringAsFixed(0)} KB' : '${(n / 1048576).toStringAsFixed(1)} MB');
