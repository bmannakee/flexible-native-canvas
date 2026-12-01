import Foundation

public enum MetalShaders {
    public static let source: String = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct FrameUniforms {
        float2 viewportSize;   // in points
        float2 cameraCenter;   // world space
        float zoom;
        float time;
        float backingScale;
        float isLightTheme;
        float4 bgColor;
        float4 gridMinorColor;
        float4 gridMajorColor;
        float4 gridOriginColor;
        float4 gridParams;     // x=style (0=blueprint,1=dots,2=lines,3=none), y=weight, z=opacity, w=showOrigin
    };

    inline float2 worldToNDC(float2 worldPos, constant FrameUniforms& u) {
        float2 screenPts = (worldPos - u.cameraCenter) * u.zoom + u.viewportSize * 0.5;
        float2 ndc = (screenPts / u.viewportSize) * 2.0 - 1.0;
        ndc.y = -ndc.y; // top-left world Y down -> Metal NDC Y up
        return ndc;
    }

    // =========================================================================
    // 1. INFINITE ARCHITECTURAL BLUEPRINT GRID (Fullscreen Triangle)
    // =========================================================================
    struct GridOut {
        float4 position [[position]];
        float2 screenPts;
    };

    vertex GridOut gridVertex(uint vid [[vertex_id]], constant FrameUniforms& u [[buffer(0)]]) {
        float2 pos[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
        GridOut out;
        out.position = float4(pos[vid], 0.0, 1.0);
        float2 uv = pos[vid] * 0.5 + 0.5;
        uv.y = 1.0 - uv.y;
        out.screenPts = uv * u.viewportSize;
        return out;
    }

    fragment float4 gridFragment(GridOut in [[stage_in]], constant FrameUniforms& u [[buffer(0)]]) {
        float2 world = (in.screenPts - u.viewportSize * 0.5) / u.zoom + u.cameraCenter;

        // Subtle radial architectural vignette
        float2 centerUV = (in.screenPts / u.viewportSize) - 0.5;
        float distSq = dot(centerUV, centerUV);
        float3 bg = u.bgColor.rgb;
        if (u.isLightTheme < 0.5) {
            bg += float3(0.012, 0.022, 0.038) * max(0.0, 1.0 - distSq * 2.2);
        } else {
            bg -= float3(0.015, 0.012, 0.008) * min(1.0, distSq * 1.4);
        }
        float4 col = float4(bg, 1.0);

        float pxPerWorld = u.zoom;
        float gridStyle = u.gridParams.x;
        float gridWeight = max(0.25, u.gridParams.y);
        float gridOpacity = clamp(u.gridParams.z, 0.0, 1.0);
        float showOrigin = u.gridParams.w;

        if (gridStyle >= 2.5 || gridOpacity <= 0.001) {
            return col;
        }

        // Minor grid (20px spacing) - fades smoothly when zoomed out
        float minorFade = smoothstep(0.28, 0.65, pxPerWorld);
        if (minorFade > 0.005) {
            float spacing = 20.0;
            float2 cell = abs(fract(world / spacing + 0.5) - 0.5) * spacing;
            if (gridStyle > 1.5) {
                // Full architectural ruled minor lines
                float dLine = min(cell.x, cell.y) * pxPerWorld;
                float halfW = 0.35 * gridWeight;
                float lineAlpha = (1.0 - smoothstep(halfW, halfW + 0.75, dLine)) * minorFade * u.gridMinorColor.a * 0.48 * gridOpacity;
                col.rgb = mix(col.rgb, u.gridMinorColor.rgb, lineAlpha);
            } else {
                // Crisp minor dot matrix (blueprint & dots styles)
                float dDot = length(cell) * pxPerWorld;
                float dotR = 0.65 * gridWeight;
                float dotAlpha = (1.0 - smoothstep(dotR, dotR + 0.80, dDot)) * minorFade * u.gridMinorColor.a * gridOpacity;
                col.rgb = mix(col.rgb, u.gridMinorColor.rgb, dotAlpha);
            }
        }

        // Major grid (100px spacing)
        float majorFade = smoothstep(0.08, 0.25, pxPerWorld);
        if (majorFade > 0.005) {
            float spacing = 100.0;
            float2 cell = abs(fract(world / spacing + 0.5) - 0.5) * spacing;
            if (gridStyle > 0.5 && gridStyle < 1.5) {
                // Dots-only style: slightly stronger dots at major intersections
                float dDot = length(cell) * pxPerWorld;
                float dotR = 1.05 * gridWeight;
                float dotAlpha = (1.0 - smoothstep(dotR, dotR + 0.85, dDot)) * majorFade * u.gridMajorColor.a * 0.85 * gridOpacity;
                col.rgb = mix(col.rgb, u.gridMajorColor.rgb, dotAlpha);
            } else {
                // Major blueprint / engineering lines
                float dLine = min(cell.x, cell.y) * pxPerWorld;
                float halfW = 0.42 * gridWeight;
                float lineAlpha = (1.0 - smoothstep(halfW, halfW + 0.75, dLine)) * majorFade * u.gridMajorColor.a * 0.52 * gridOpacity;
                col.rgb = mix(col.rgb, u.gridMajorColor.rgb, lineAlpha);

                // Tiny technical crosshairs at major intersections in blueprint style
                if (gridStyle < 0.5) {
                    float armW = 0.6 * gridWeight;
                    float armL = 3.5 * max(0.8, gridWeight);
                    float dCross = min(
                        max(cell.x * pxPerWorld - armW, cell.y * pxPerWorld - armL),
                        max(cell.y * pxPerWorld - armW, cell.x * pxPerWorld - armL)
                    );
                    float crossAlpha = (1.0 - smoothstep(0.0, 0.9, dCross)) * majorFade * u.gridMajorColor.a * 0.7 * gridOpacity;
                    col.rgb = mix(col.rgb, u.gridMajorColor.rgb, crossAlpha);
                }
            }
        }

        // Super-major grid lines (500px spacing) for wide architectural zoom-outs
        if (gridStyle < 0.5 || gridStyle > 1.5) {
            float spacing = 500.0;
            float2 cell = abs(fract(world / spacing + 0.5) - 0.5) * spacing;
            float dLine = min(cell.x, cell.y) * pxPerWorld;
            float halfW = 0.5 * gridWeight;
            float superAlpha = (1.0 - smoothstep(halfW, halfW + 0.85, dLine)) * u.gridMajorColor.a * 0.45 * gridOpacity;
            col.rgb = mix(col.rgb, u.gridMajorColor.rgb, superAlpha);
        }

        // Origin X/Y architectural datum axes
        if (showOrigin > 0.5) {
            float dOrigin = min(abs(world.x), abs(world.y)) * pxPerWorld;
            float halfW = 0.5 * gridWeight;
            float originAlpha = (1.0 - smoothstep(halfW, halfW + 0.95, dOrigin)) * u.gridOriginColor.a * gridOpacity;
            col.rgb = mix(col.rgb, u.gridOriginColor.rgb, originAlpha);
        }

        return col;
    }

    // =========================================================================
    // 2. INSTANCED SDF NODES (10,000+ nodes at 120fps)
    // =========================================================================
    struct NodeInstance {
        float4 rect;          // x, y, width, height (world)
        float4 fillColor;
        float4 accentColor;
        uint shapeId;         // 0=blueprint,1=rounded,2=pill,3=diamond,4=circle,5=doubleCircle,6=cylinder,7=container,8=note
        uint flags;           // bit0=selected, bit1=hovered, bit2=highlighted, bit3=hasCodeRef
        float pulse;          // 0..1 agent touch pulse
        float cornerRadius;
    };

    struct NodeOut {
        float4 position [[position]];
        float2 localPos;      // centered coordinates in world units (-half..+half + pad)
        float2 halfSize;
        float4 fillColor;
        float4 accentColor;
        uint shapeId;
        uint flags;
        float pulse;
        float cornerRadius;
        float zoom;
    };

    constant float2 kQuadVerts[6] = {
        float2(-1.0, -1.0), float2( 1.0, -1.0), float2(-1.0,  1.0),
        float2( 1.0, -1.0), float2( 1.0,  1.0), float2(-1.0,  1.0)
    };

    vertex NodeOut nodeVertex(
        uint vid [[vertex_id]],
        uint iid [[instance_id]],
        constant FrameUniforms& u [[buffer(0)]],
        device const NodeInstance* instances [[buffer(1)]]
    ) {
        NodeInstance inst = instances[iid];
        float2 halfSize = inst.rect.zw * 0.5;
        float2 center = inst.rect.xy + halfSize;
        float pad = 18.0 / max(u.zoom, 0.25); // glow/shadow margin in world units
        float2 q = kQuadVerts[vid];
        float2 local = q * (halfSize + pad);
        float2 world = center + local;

        NodeOut out;
        out.position = float4(worldToNDC(world, u), 0.0, 1.0);
        out.localPos = local;
        out.halfSize = halfSize;
        out.fillColor = inst.fillColor;
        out.accentColor = inst.accentColor;
        out.shapeId = inst.shapeId;
        out.flags = inst.flags;
        out.pulse = inst.pulse;
        out.cornerRadius = inst.cornerRadius;
        out.zoom = u.zoom;
        return out;
    }

    inline float sdRoundedBox(float2 p, float2 b, float r) {
        float2 q = abs(p) - b + r;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    }

    inline float sdDiamond(float2 p, float2 b) {
        float2 q = abs(p);
        float h = (q.x / max(b.x, 1.0) + q.y / max(b.y, 1.0) - 1.0);
        float scale = 1.0 / length(float2(1.0 / max(b.x, 1.0), 1.0 / max(b.y, 1.0)));
        return h * scale;
    }

    fragment float4 nodeFragment(NodeOut in [[stage_in]], constant FrameUniforms& u [[buffer(0)]]) {
        float2 p = in.localPos;
        float2 hs = in.halfSize;
        float aa = max(0.75 / max(in.zoom, 0.05), 0.45);

        bool isSelected = (in.flags & 1u) != 0u;
        bool isHovered = (in.flags & 2u) != 0u;
        bool isHighlighted = (in.flags & 4u) != 0u;
        bool isDashed = (in.flags & 16u) != 0u;
        bool isFlagged = (in.flags & 32u) != 0u;

        float d = 0.0;
        if (in.shapeId == 2u) {
            // Pill
            float r = min(hs.x, hs.y);
            d = sdRoundedBox(p, hs, r);
        } else if (in.shapeId == 3u) {
            // Diamond
            d = sdDiamond(p, hs);
        } else if (in.shapeId == 4u || in.shapeId == 5u) {
            // Circle / Double circle
            float r = min(hs.x, hs.y) * 0.90;
            d = length(p) - r;
        } else if (in.shapeId == 6u) {
            // Cylinder (rounded tall rect + top ellipse visual)
            d = sdRoundedBox(p, hs, min(10.0, hs.x * 0.25));
        } else {
            d = sdRoundedBox(p, hs, in.cornerRadius);
        }

        float4 result = float4(0.0);

        // Subtle technical drop shadow / outer glow
        if (in.shapeId != 7u) {
            float shadowDist = sdRoundedBox(p - float2(0.0, 3.0), hs, in.cornerRadius);
            float shadowAlpha = (1.0 - smoothstep(-2.0, 12.0, shadowDist)) * (u.isLightTheme < 0.5 ? 0.38 : 0.12);
            float3 shadowCol = float3(0.0, 0.02, 0.05);
            result = float4(shadowCol, shadowAlpha);
        }

        // Selection, Warning Flag, or Agent Pulse outer halo
        if (isSelected || isHighlighted || isFlagged || in.pulse > 0.01) {
            float glowWidth = isFlagged
                ? 7.5 / max(in.zoom, 0.35)
                : (isSelected ? 6.0 / max(in.zoom, 0.35) : (10.0 * in.pulse + 4.0) / max(in.zoom, 0.35));
            float haloStrength = isFlagged ? 0.48 : (isSelected ? 0.34 : max(0.28, in.pulse * 0.65));
            float halo = (1.0 - smoothstep(0.0, glowWidth, max(0.0, d))) * haloStrength;
            float3 haloCol = isFlagged
                ? in.accentColor.rgb
                : ((in.pulse > 0.05 || isHighlighted) ? float3(0.13, 0.83, 0.93) : in.accentColor.rgb);
            result.rgb = mix(result.rgb, haloCol, halo);
            result.a = max(result.a, halo);
        }

        // Fill body
        float fillMask = 1.0 - smoothstep(-aa, aa, d);
        if (fillMask > 0.001) {
            float4 bodyCol = in.fillColor;

            // Blueprint subtle top-to-bottom sheen
            float grad = clamp((p.y + hs.y) / max(hs.y * 2.0, 1.0), 0.0, 1.0);
            if (u.isLightTheme < 0.5) {
                bodyCol.rgb += float3(0.024, 0.032, 0.048) * (1.0 - grad);
            } else {
                bodyCol.rgb -= float3(0.012, 0.014, 0.018) * grad;
            }

            // Shape-specific interior accents
            if (in.shapeId == 0u) {
                // Technical blueprint left accent bar (3.5px)
                float barMask = 1.0 - smoothstep(-aa, aa, (p.x + hs.x) - 3.5);
                bodyCol.rgb = mix(bodyCol.rgb, in.accentColor.rgb, barMask * 0.95);
            } else if (in.shapeId == 7u) {
                // Module container header strip (top 34px)
                float headerY = p.y + hs.y;
                if (headerY < 34.0) {
                    bodyCol.rgb = mix(bodyCol.rgb, in.accentColor.rgb, 0.14);
                    bodyCol.a = max(bodyCol.a, 0.78);
                }
                // Crisp divider line below header
                float divDist = abs(headerY - 34.0);
                float divMask = 1.0 - smoothstep(0.4, 0.4 + aa, divDist);
                bodyCol.rgb = mix(bodyCol.rgb, in.accentColor.rgb, divMask * 0.42);
            } else if (in.shapeId == 4u) {
                // Initial state: solid filled accent circle
                bodyCol = float4(in.accentColor.rgb, 1.0);
            } else if (in.shapeId == 5u) {
                // Final state: bullseye inner filled circle
                float rInner = min(hs.x, hs.y) * 0.52;
                float innerMask = 1.0 - smoothstep(-aa, aa, length(p) - rInner);
                bodyCol.rgb = mix(bodyCol.rgb, in.accentColor.rgb, innerMask);
            } else if (in.shapeId == 6u) {
                // Database cylinder top ellipse cap
                float capH = min(13.0, hs.y * 0.30);
                float2 ep = float2(p.x / max(hs.x * 0.96, 1.0), (p.y + hs.y - capH) / max(capH, 1.0));
                float eDist = length(ep) - 1.0;
                float capMask = 1.0 - smoothstep(-0.08, 0.08, eDist);
                bodyCol.rgb = mix(bodyCol.rgb, in.accentColor.rgb, capMask * 0.22);
                float rimMask = 1.0 - smoothstep(0.0, 0.12, abs(eDist));
                bodyCol.rgb = mix(bodyCol.rgb, in.accentColor.rgb, rimMask * 0.65);
            } else if (in.shapeId == 8u) {
                // Folded corner hint on note
                float fold = (p.x - hs.x + 16.0) + (p.y + hs.y - 16.0);
                if (p.x > hs.x - 16.0 && p.y < -hs.y + 16.0 && fold < 0.0) {
                    bodyCol.rgb = mix(bodyCol.rgb, in.accentColor.rgb, 0.28);
                }
            }

            result = mix(result, bodyCol, fillMask);
        }

        // Crisp border stroke
        float strokePx = isFlagged ? 2.4 : (isSelected ? 2.1 : (isHovered ? 1.75 : 1.3));
        float strokeWorld = strokePx / max(in.zoom, 0.22);
        float borderMask = 1.0 - smoothstep(strokeWorld * 0.5 - aa * 0.6, strokeWorld * 0.5 + aa * 0.6, abs(d));

        if ((in.shapeId == 7u && !isSelected) || isDashed) {
            // Architectural dashed perimeter for module containers or removed/annotated elements
            float perim = (abs(p.x) > hs.x - 4.0) ? p.y : p.x;
            float dash = step(0.35, fract(perim / 14.0));
            borderMask *= dash;
        }

        if (borderMask > 0.001) {
            float4 borderCol = in.accentColor;
            borderCol.a = (isSelected || isFlagged) ? 1.0 : (isHovered ? 0.95 : (in.shapeId == 7u ? 0.58 : 0.72));
            if (in.pulse > 0.05) {
                borderCol.rgb = mix(borderCol.rgb, float3(0.22, 0.88, 0.98), in.pulse);
                borderCol.a = 1.0;
            }
            result.rgb = mix(result.rgb, borderCol.rgb, borderMask * borderCol.a);
            result.a = max(result.a, borderMask * borderCol.a);
        }

        // Crisp technical reticle corner ticks on selected blueprint nodes
        if (isSelected && in.shapeId != 4u && in.shapeId != 5u && in.shapeId != 3u) {
            float2 ap = abs(p);
            float2 cornerDelta = ap - (hs + 4.0 / max(in.zoom, 0.35));
            float tickLen = 7.0 / max(in.zoom, 0.35);
            bool inCornerZone = (ap.x > hs.x - tickLen) && (ap.y > hs.y - tickLen);
            if (inCornerZone) {
                float td = abs(max(cornerDelta.x, cornerDelta.y));
                float tMask = 1.0 - smoothstep(0.4 / max(in.zoom, 0.35), 1.2 / max(in.zoom, 0.35), td);
                if (tMask > 0.01 && max(cornerDelta.x, cornerDelta.y) < 1.5 / max(in.zoom, 0.35)) {
                    result.rgb = mix(result.rgb, in.accentColor.rgb, tMask * 0.85);
                    result.a = max(result.a, tMask * 0.85);
                }
            }
        }

        if (result.a < 0.002) discard_fragment();
        return result;
    }

    // =========================================================================
    // 3. INSTANCED ANTI-ALIASED EDGE SEGMENTS (Solid / Dashed / Dotted + Flow Pulse)
    // =========================================================================
    struct EdgeSegInstance {
        float2 p0;
        float2 p1;
        float4 color;
        float width;
        float arcStart;
        float totalLength;
        uint styleFlags; // bits 0..1: 0=solid, 1=dashed, 2=dotted; bit 2: animated; bit 3: selected/highlighted
    };

    struct EdgeSegOut {
        float4 position [[position]];
        float2 localCoord; // x along segment [0..len], y perpendicular
        float segLen;
        float halfWidth;
        float arcStart;
        float totalLength;
        float4 color;
        uint styleFlags;
        float zoom;
    };

    vertex EdgeSegOut edgeSegVertex(
        uint vid [[vertex_id]],
        uint iid [[instance_id]],
        constant FrameUniforms& u [[buffer(0)]],
        device const EdgeSegInstance* segs [[buffer(1)]]
    ) {
        EdgeSegInstance s = segs[iid];
        float2 diff = s.p1 - s.p0;
        float len = max(length(diff), 0.0001);
        float2 dir = diff / len;
        float2 perp = float2(-dir.y, dir.x);

        float hw = max(s.width * 0.5, 0.85 / max(u.zoom, 0.25));
        float pad = 2.5 / max(u.zoom, 0.25);
        float2 q = kQuadVerts[vid]; // -1..1

        float along = (q.x < 0.0) ? -pad : (len + pad);
        float across = q.y * (hw + pad);
        float2 world = s.p0 + dir * along + perp * across;

        EdgeSegOut out;
        out.position = float4(worldToNDC(world, u), 0.0, 1.0);
        out.localCoord = float2(along, across);
        out.segLen = len;
        out.halfWidth = hw;
        out.arcStart = s.arcStart;
        out.totalLength = max(s.totalLength, 1.0);
        out.color = s.color;
        out.styleFlags = s.styleFlags;
        out.zoom = u.zoom;
        return out;
    }

    fragment float4 edgeSegFragment(EdgeSegOut in [[stage_in]], constant FrameUniforms& u [[buffer(0)]]) {
        float clampedX = clamp(in.localCoord.x, 0.0, in.segLen);
        float2 closest = float2(clampedX, 0.0);
        float dist = length(in.localCoord - closest);
        float aa = max(0.75 / max(in.zoom, 0.08), 0.35);

        float alpha = 1.0 - smoothstep(in.halfWidth - aa * 0.6, in.halfWidth + aa * 0.6, dist);
        if (alpha < 0.005) discard_fragment();

        float arcPos = in.arcStart + clampedX;
        uint lineStyle = in.styleFlags & 3u;
        bool animated = (in.styleFlags & 4u) != 0u;
        bool highlighted = (in.styleFlags & 8u) != 0u;

        if (lineStyle == 1u) {
            // Dashed
            float period = 13.0;
            float phase = fract((arcPos - (animated ? u.time * 28.0 : 0.0)) / period);
            if (phase > 0.58) discard_fragment();
        } else if (lineStyle == 2u) {
            // Dotted
            float period = 7.0;
            float phase = fract((arcPos - (animated ? u.time * 22.0 : 0.0)) / period);
            if (phase > 0.36) discard_fragment();
        }

        float4 col = in.color;
        if (highlighted) {
            col.rgb = mix(col.rgb, float3(0.35, 0.88, 1.0), 0.45);
            col.a = 1.0;
        }

        // Animated data-flow energy pulse traveling along solid/dashed edges
        if (animated) {
            float speed = 95.0;
            float pulseSpacing = max(140.0, in.totalLength * 0.55);
            float p = fract((arcPos - u.time * speed) / pulseSpacing);
            float glow = exp(-pow((p - 0.5) * 14.0, 2.0));
            col.rgb = mix(col.rgb, float3(0.55, 0.96, 1.0), glow * 0.85);
            col.a = min(1.0, col.a + glow * 0.4);
        }

        return float4(col.rgb, col.a * alpha);
    }

    // =========================================================================
    // 4. FLAT COLOR TRIANGLES (Arrowheads, Marquee, Handles, Alignment Guides)
    // =========================================================================
    struct FlatVertex {
        float2 worldPos;
        float4 color;
    };

    struct FlatOut {
        float4 position [[position]];
        float4 color;
    };

    vertex FlatOut flatVertex(
        uint vid [[vertex_id]],
        constant FrameUniforms& u [[buffer(0)]],
        device const FlatVertex* verts [[buffer(1)]]
    ) {
        FlatVertex v = verts[vid];
        FlatOut out;
        out.position = float4(worldToNDC(v.worldPos, u), 0.0, 1.0);
        out.color = v.color;
        return out;
    }

    fragment float4 flatFragment(FlatOut in [[stage_in]]) {
        return in.color;
    }

    // =========================================================================
    // 5. TEXTURED QUADS (Retina CoreText Node Content & Edge Labels)
    // =========================================================================
    struct TextQuadUniform {
        float4 worldRect; // x, y, w, h
        float opacity;
    };

    struct TextQuadOut {
        float4 position [[position]];
        float2 uv;
        float opacity;
    };

    vertex TextQuadOut textQuadVertex(
        uint vid [[vertex_id]],
        constant FrameUniforms& u [[buffer(0)]],
        constant TextQuadUniform& q [[buffer(1)]]
    ) {
        float2 uvVerts[6] = {
            float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
            float2(1.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
        };
        float2 uv = uvVerts[vid];
        float2 world = q.worldRect.xy + uv * q.worldRect.zw;
        TextQuadOut out;
        out.position = float4(worldToNDC(world, u), 0.0, 1.0);
        out.uv = uv;
        out.opacity = q.opacity;
        return out;
    }

    fragment float4 textQuadFragment(
        TextQuadOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]]
    ) {
        constexpr sampler s(mag_filter::linear, min_filter::linear, mip_filter::linear, address::clamp_to_edge);
        float4 c = tex.sample(s, in.uv);
        c.a *= in.opacity;
        if (c.a < 0.004) discard_fragment();
        return c;
    }
    """#
}
