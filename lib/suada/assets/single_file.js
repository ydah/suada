const manifest = JSON.parse(document.getElementById("suada-deck").textContent);
manifest.css = URL.createObjectURL(new Blob([manifest.cssText], {type: "text/css"}));

viewer(manifest).catch(showError);
