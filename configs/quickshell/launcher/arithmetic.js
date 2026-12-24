.pragma library

// The answer to a sum as text, or null if the text is not one. It takes
// + - * / ^, brackets, and % for a percentage.
function evaluate(text) {
  const sum = text.replace(/[\s,]/g, "");
  // Only numbers and operators get past this, so nothing else can be run. A
  // number by itself is not a sum.
  if (!/^[\d.+\-*\/^%()]+$/.test(sum) || !/\d.*[+\-*\/^%]/.test(sum))
    return null;
  try {
    const answer = eval(sum.replace(/%/g, "/100").replace(/\^/g, "**"));
    // Rounded to hide what binary fractions add, as in 0.1 + 0.2.
    return Number.isFinite(answer) ? String(Number(answer.toPrecision(12))) : null;
  } catch (e) {
    // Not finished yet.
    return null;
  }
}
