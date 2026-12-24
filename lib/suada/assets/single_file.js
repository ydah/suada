const manifest = JSON.parse(document.getElementById("suada-deck").textContent);
manifest.css = URL.createObjectURL(new Blob([manifest.cssText], {type: "text/css"}));
for (const item of document.querySelectorAll("#reader [data-src], #reader [data-poster]")) {
  for (const name of ["src", "poster"]) if (item.dataset[name]) item.setAttribute(name, manifest.assets[item.dataset[name]] ?? item.dataset[name]);
}

player(manifest).catch(showError);
