const manifest = JSON.parse(document.getElementById("suada-deck").textContent);
manifest.css = URL.createObjectURL(new Blob([manifest.cssText], {type: "text/css"}));

// Chrome resolves font names in a shadow tree against font faces registered on the document.
function keepFontFaces(sheet) {
  for (let i = sheet.cssRules.length - 1; i >= 0; i--) {
    const rule = sheet.cssRules[i];
    if (rule instanceof CSSFontFaceRule || (rule instanceof CSSGroupingRule && keepFontFaces(rule))) continue;
    sheet.deleteRule(i);
  }
  return sheet.cssRules.length;
}
const fonts = new CSSStyleSheet();
fonts.replaceSync(manifest.cssText);
if (keepFontFaces(fonts)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, fonts];
viewer(manifest).catch(showError);
