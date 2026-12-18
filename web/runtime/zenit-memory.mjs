// Decode a bounded byte range without making a TypedArray view for each string.
// Match TextDecoder's UTF-8 replacement and leading BOM behavior.
export function decodeUtf8(bytes, start, length, end = bytes.length) {
  if (length === 0) return '';
  const stop = start + length;
  if (start < 0 || length < 0 || stop > end || end > bytes.length) throw new RangeError('zenit: string outside its byte stream');
  let text = '';
  let i = start;
  if (length >= 3 && bytes[i] === 0xef && bytes[i + 1] === 0xbb && bytes[i + 2] === 0xbf) i += 3;
  while (i < stop) {
    const first = bytes[i++];
    if (first < 0x80) {
      text += String.fromCharCode(first);
      continue;
    }
    let more, cp;
    if (first >= 0xc2 && first <= 0xdf) { more = 1; cp = first & 0x1f; }
    else if (first >= 0xe0 && first <= 0xef) { more = 2; cp = first & 0x0f; }
    else if (first >= 0xf0 && first <= 0xf4) { more = 3; cp = first & 7; }
    else { text += '\ufffd'; continue; }
    let low = first === 0xe0 ? 0xa0 : first === 0xf0 ? 0x90 : 0x80;
    let high = first === 0xed ? 0x9f : first === 0xf4 ? 0x8f : 0xbf;
    while (more > 0 && i < stop) {
      const next = bytes[i];
      if (next < low || next > high) break;
      i++;
      cp = (cp << 6) | (next & 0x3f);
      more--;
      low = 0x80;
      high = 0xbf;
    }
    text += more ? '\ufffd' : String.fromCodePoint(cp);
  }
  return text;
}

export function contourLength(points, at, end) {
  if (at < 0 || at >= end || end > points.length) throw new RangeError('zenit: contour outside its point stream');
  const n = points[at];
  if (!Number.isInteger(n) || n < 0 || n > (end - at - 1) / 2) throw new RangeError('zenit: invalid contour length');
  return n;
}
