/// Remove the given characters from both ends, like Kotlin String.trim(chars).
String trimChars(String s, String chars) {
  var start = 0;
  var end = s.length;
  while (start < end && chars.contains(s[start])) {
    start++;
  }
  while (end > start && chars.contains(s[end - 1])) {
    end--;
  }
  return s.substring(start, end);
}

/// "Ali, Mei and Siti".
String joinNames(List<String> names) => names.length <= 1
    ? names.join(', ')
    : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
