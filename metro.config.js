const { getDefaultConfig } = require('expo/metro-config');

const config = getDefaultConfig(__dirname);

// Izinkan Metro mengenali aset biner SQLite dan PMTiles bila dirujuk saat bundling.
config.resolver.assetExts = [...config.resolver.assetExts, 'sqlite', 'pmtiles'];

module.exports = config;
