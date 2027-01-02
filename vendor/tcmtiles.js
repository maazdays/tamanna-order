/* TCM Fresh map tiles: Ola Maps (key works only on tcmfresh.com), falls back to OpenStreetMap if Ola fails */
window.tcmTiles = function (L) {
  var ola = 'https://api.olamaps.io/tiles/v1/styles/default-light-standard/{z}/{x}/{y}.png?api_key=PRDurcBTCDqnNtzs4fAiMwpwwJ2wQG55E2RiVdAg';
  var osm = 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png';
  var onOla = false; /* map picture uses OpenStreetMap (free, unlimited); Ola is used only for apartment search and names */
  var layer = L.tileLayer(onOla ? ola : osm, { maxZoom: 19, subdomains: 'abc', crossOrigin: 'anonymous', attribution: onOla ? '© Ola Maps' : '© OpenStreetMap' });
  var bad = 0;
  layer.on('tileerror', function () {
    if (!onOla) return;
    if (++bad >= 3) {
      onOla = false;
      layer.setUrl(osm);
      try { if (layer._map && layer._map.attributionControl) { layer._map.attributionControl.removeAttribution('© Ola Maps'); layer._map.attributionControl.addAttribution('© OpenStreetMap'); } } catch (_) {}
    }
  });
  return layer;
};
