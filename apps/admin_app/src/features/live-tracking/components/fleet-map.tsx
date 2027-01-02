import * as React from "react";

import { LocateFixed, RotateCcw } from "lucide-react";
import type { GeoJSONSource, Map as MapLibreMap } from "maplibre-gl";

import { Button } from "@/components/ui/button";

import { DEFAULT_CENTER, DEFAULT_ZOOM, FALLBACK_STYLE_URL, FRESHNESS_META } from "../config/constants";
import type { LiveRider } from "../model/types";

const RASTER_FALLBACK_STYLE = {
  version: 8,
  sources: {
    osmRaster: {
      type: "raster",
      tiles: [
        "https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png",
        "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
      ],
      tileSize: 256,
      attribution: "© OpenStreetMap contributors · © CARTO",
    },
  },
  layers: [
    {
      id: "osm-raster-tiles",
      type: "raster",
      source: "osmRaster",
      minzoom: 0,
      maxzoom: 19,
    },
  ],
};

type FleetMapProps = {
  styleUrl: string;
  filteredRiders: LiveRider[];
  selectedRiderId: string | null;
  onSelectRider: (riderId: string) => void;
  onMapError: (reason: string) => void;
};

function toTrailGeoJson(riders: LiveRider[]) {
  return {
    type: "FeatureCollection" as const,
    features: riders
      .filter((r) => Array.isArray(r.trail) && r.trail.length >= 2)
      .map((r) => ({
        type: "Feature" as const,
        geometry: {
          type: "LineString" as const,
          coordinates: (r.trail ?? [])
            .filter((pt) => Array.isArray(pt) && pt.length >= 2)
            .map(([la, ln]) => [Number(ln), Number(la)] as [number, number]),
        },
        properties: {
          rider_id: r.rider_id,
        },
      })),
  };
}

function toGeoJson(riders: LiveRider[]) {
  return {
    type: "FeatureCollection" as const,
    features: riders
      .filter((r) => r.has_location && r.lat != null && r.lng != null)
      .map((r) => ({
        type: "Feature" as const,
        geometry: {
          type: "Point" as const,
          coordinates: [Number(r.lng), Number(r.lat)] as [number, number],
        },
        properties: {
          rider_id: r.rider_id,
          label: r.rider_name ?? r.rider_id.slice(0, 6),
          freshness: r.freshness,
          color: FRESHNESS_META[r.freshness]?.colorHex ?? "#64748b",
          pending_stops: r.pending_stops,
          heading_deg: Number(r.heading_deg ?? 0),
          moving: r.freshness === "live" && Number(r.speed_mps ?? 0) >= 0.5 ? 1 : 0,
        },
      })),
  };
}

export function FleetMap({ styleUrl, filteredRiders, selectedRiderId, onSelectRider, onMapError }: FleetMapProps) {
  const containerRef = React.useRef<HTMLDivElement | null>(null);
  const mapRef = React.useRef<MapLibreMap | null>(null);
  const readyRef = React.useRef(false);
  const initialFitDoneRef = React.useRef(false);
  const latestRidersRef = React.useRef<LiveRider[]>(filteredRiders);
  latestRidersRef.current = filteredRiders;

  const onSelectRef = React.useRef(onSelectRider);
  onSelectRef.current = onSelectRider;
  const onErrorRef = React.useRef(onMapError);
  onErrorRef.current = onMapError;

  const [mapReady, setMapReady] = React.useState(false);

  React.useEffect(() => {
    if (typeof window === "undefined" || !containerRef.current) return;
    let disposed = false;
    let map: MapLibreMap | null = null;

    const boot = async () => {
      try {
        await import("maplibre-gl/dist/maplibre-gl.css");
        const maplibregl = await import("maplibre-gl");
        if (disposed || !containerRef.current) return;

        const activeMap = new maplibregl.Map({
          container: containerRef.current,
          style: styleUrl || FALLBACK_STYLE_URL,
          center: DEFAULT_CENTER,
          zoom: DEFAULT_ZOOM,
          attributionControl: { compact: true },
        });
        map = activeMap;
        activeMap.addControl(new maplibregl.NavigationControl({ showCompass: false }), "top-right");
        mapRef.current = activeMap;

        let errorCount = 0;
        let usingRasterFallback = false;
        activeMap.on("error", () => {
          errorCount += 1;
          if (errorCount >= 4 && !readyRef.current && !usingRasterFallback) {
            usingRasterFallback = true;
            errorCount = 0;
            activeMap.setStyle(RASTER_FALLBACK_STYLE as never);
            return;
          }
          if (errorCount >= 4 && !readyRef.current) {
            onErrorRef.current("Map tiles could not be loaded.");
          }
        });

        activeMap.on("load", () => {
          if (disposed) return;
          readyRef.current = true;
          setMapReady(true);

          activeMap.addSource("rider-trails", {
            type: "geojson",
            data: toTrailGeoJson(latestRidersRef.current),
          });

          activeMap.addLayer({
            id: "rider-trails-line",
            type: "line",
            source: "rider-trails",
            layout: {
              "line-cap": "round",
              "line-join": "round",
            },
            paint: {
              "line-color": "#f97316",
              "line-width": 3.5,
              "line-opacity": 0.85,
            },
          });

          activeMap.addSource("riders", {
            type: "geojson",
            data: toGeoJson(latestRidersRef.current),
            cluster: true,
            clusterMaxZoom: 14,
            clusterRadius: 48,
          });

          activeMap.addLayer({
            id: "rider-clusters",
            type: "circle",
            source: "riders",
            filter: ["has", "point_count"],
            paint: {
              "circle-color": "#0284c7",
              "circle-radius": ["step", ["get", "point_count"], 18, 10, 24, 30, 30],
              "circle-stroke-width": 2,
              "circle-stroke-color": "#ffffff",
            },
          });

          activeMap.addLayer({
            id: "rider-cluster-count",
            type: "symbol",
            source: "riders",
            filter: ["has", "point_count"],
            layout: {
              "text-field": ["get", "point_count_abbreviated"],
              "text-size": 12,
            },
            paint: { "text-color": "#ffffff" },
          });

          activeMap.addLayer({
            id: "rider-points",
            type: "circle",
            source: "riders",
            filter: ["!", ["has", "point_count"]],
            paint: {
              "circle-radius": 8,
              "circle-color": ["get", "color"],
              "circle-stroke-width": 2.5,
              "circle-stroke-color": "#ffffff",
            },
          });

          activeMap.addLayer({
            id: "rider-labels",
            type: "symbol",
            source: "riders",
            filter: ["!", ["has", "point_count"]],
            layout: {
              "text-field": ["get", "label"],
              "text-size": 11,
              "text-offset": [0, 1.35],
              "text-anchor": "top",
            },
            paint: {
              "text-color": "#0f172a",
              "text-halo-color": "#ffffff",
              "text-halo-width": 1.5,
            },
          });

          activeMap.addLayer({
            id: "rider-headings",
            type: "symbol",
            source: "riders",
            filter: ["all", ["!", ["has", "point_count"]], ["==", ["get", "moving"], 1]],
            layout: {
              "text-field": "▲",
              "text-size": 10,
              "text-rotate": ["get", "heading_deg"],
              "text-offset": [0, -1.35],
              "text-allow-overlap": true,
              "text-ignore-placement": true,
            },
            paint: {
              "text-color": ["get", "color"],
              "text-halo-color": "#ffffff",
              "text-halo-width": 1,
            },
          });

          activeMap.on("click", "rider-clusters", async (e) => {
            const features = activeMap.queryRenderedFeatures(e.point, { layers: ["rider-clusters"] });
            const clusterId = features[0]?.properties?.cluster_id;
            if (clusterId == null) return;
            const src = activeMap.getSource("riders") as GeoJSONSource | undefined;
            if (!src) return;
            try {
              const zoom = await src.getClusterExpansionZoom(Number(clusterId));
              const coords = (features[0].geometry as { coordinates?: [number, number] }).coordinates;
              if (coords) activeMap.easeTo({ center: coords, zoom });
            } catch {
              // Ignore cluster zoom failures when map style transitions.
            }
          });

          activeMap.on("click", "rider-points", (e) => {
            const rid = e.features?.[0]?.properties?.rider_id;
            if (typeof rid === "string") onSelectRef.current(rid);
          });

          activeMap.on("mouseenter", "rider-points", () => {
            activeMap.getCanvas().style.cursor = "pointer";
          });
          activeMap.on("mouseleave", "rider-points", () => {
            activeMap.getCanvas().style.cursor = "";
          });
        });
      } catch {
        onErrorRef.current("WebGL map could not initialize in this browser.");
      }
    };

    void boot();
    return () => {
      disposed = true;
      readyRef.current = false;
      mapRef.current = null;
      if (map) {
        try {
          map.remove();
        } catch {
          // ignore
        }
      }
    };
  }, [styleUrl]);

  // Direct source.setData() mutation without re-creating the map instance + one-shot fitBounds
  React.useEffect(() => {
    const map = mapRef.current;
    if (!map || !readyRef.current) return;
    const src = map.getSource("riders") as GeoJSONSource | undefined;
    if (src) {
      void src.setData(toGeoJson(filteredRiders));
    }
    const trailSrc = map.getSource("rider-trails") as GeoJSONSource | undefined;
    if (trailSrc) {
      void trailSrc.setData(toTrailGeoJson(filteredRiders));
    }
    if (!initialFitDoneRef.current) {
      const located = filteredRiders.filter((r) => r.has_location && r.lat != null && r.lng != null);
      if (located.length > 0) {
        initialFitDoneRef.current = true;
        if (located.length === 1) {
          map.easeTo({ center: [Number(located[0].lng), Number(located[0].lat)], zoom: 14, duration: 300 });
        } else {
          let minLng = Number(located[0].lng);
          let maxLng = minLng;
          let minLat = Number(located[0].lat);
          let maxLat = minLat;
          for (const r of located) {
            minLng = Math.min(minLng, Number(r.lng));
            maxLng = Math.max(maxLng, Number(r.lng));
            minLat = Math.min(minLat, Number(r.lat));
            maxLat = Math.max(maxLat, Number(r.lat));
          }
          map.fitBounds(
            [
              [minLng, minLat],
              [maxLng, maxLat],
            ],
            { padding: 60, maxZoom: 15, duration: 350 },
          );
        }
      }
    }
  }, [filteredRiders]);

  // Smooth pan to selected rider (honors prefers-reduced-motion)
  React.useEffect(() => {
    const map = mapRef.current;
    if (!map || !readyRef.current || !selectedRiderId) return;
    const r = filteredRiders.find((x) => x.rider_id === selectedRiderId);
    if (!r?.has_location || r.lat == null || r.lng == null) return;
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    map.easeTo({
      center: [Number(r.lng), Number(r.lat)],
      zoom: Math.max(map.getZoom(), 14),
      duration: reduced ? 0 : 450,
    });
  }, [selectedRiderId, filteredRiders]);

  const handleRecenter = () => {
    const map = mapRef.current;
    if (!map) return;
    const located = filteredRiders.filter((r) => r.has_location && r.lat != null && r.lng != null);
    if (located.length === 0) {
      map.easeTo({ center: DEFAULT_CENTER, zoom: DEFAULT_ZOOM, duration: 300 });
      return;
    }
    if (located.length === 1) {
      map.easeTo({ center: [Number(located[0].lng), Number(located[0].lat)], zoom: 14, duration: 300 });
      return;
    }
    let minLng = Number(located[0].lng);
    let maxLng = minLng;
    let minLat = Number(located[0].lat);
    let maxLat = minLat;
    for (const r of located) {
      minLng = Math.min(minLng, Number(r.lng));
      maxLng = Math.max(maxLng, Number(r.lng));
      minLat = Math.min(minLat, Number(r.lat));
      maxLat = Math.max(maxLat, Number(r.lat));
    }
    map.fitBounds(
      [
        [minLng, minLat],
        [maxLng, maxLat],
      ],
      { padding: 60, maxZoom: 15, duration: 350 },
    );
  };

  return (
    <div className="relative h-[540px] w-full overflow-hidden rounded-xl border bg-muted/30">
      <div ref={containerRef} className="h-full w-full" />
      {!mapReady ? (
        <div className="pointer-events-none absolute inset-0 flex items-center justify-center bg-background/60 backdrop-blur-[1px]">
          <span className="text-muted-foreground text-sm">Loading fleet map…</span>
        </div>
      ) : null}
      <div className="absolute top-3 left-3 flex items-center gap-2">
        <Button size="sm" variant="secondary" className="shadow-sm" onClick={handleRecenter}>
          <LocateFixed className="mr-1.5 size-3.5" />
          Recenter
        </Button>
        <Button
          size="sm"
          variant="secondary"
          className="shadow-sm"
          onClick={() => mapRef.current?.easeTo({ center: DEFAULT_CENTER, zoom: DEFAULT_ZOOM, duration: 250 })}
        >
          <RotateCcw className="mr-1.5 size-3.5" />
          Reset
        </Button>
      </div>
    </div>
  );
}
