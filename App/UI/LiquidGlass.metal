#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The whole glass of the bubbles, in one pass over a still backdrop image:
// contact shadows, lensing (magnified middle, refraction band at the rim, red/blue split),
// a faint body tint, a darker inner edge, a sheen across the top and a thin specular rim lit from the top left.
// `circles` holds x, y, radius and "checked" for each bubble, in the layer's coordinates. "checked" springs from 0 to 1
// (with overshoot): it fades in the orange tint and snaps the orange ring in from slightly outside, with its glow.

/// Premultiplied "source over".
static half4 over(half4 top, half4 bottom) {
    return top + bottom * (1.0h - top.a);
}

/// The soft shadow every bubble casts below itself, at `p`.
static float shadowAt(float2 p, device const float *circles, int count) {
    float shade = 0.0;
    for (int i = 0; i + 3 < count; i += 4) {
        float r = circles[i + 2];
        if (r < 0.5) {
            continue;
        }
        float2 c = float2(circles[i], circles[i + 1] + r * 0.2);
        float d = length(p - c) / (r * 0.95);
        shade += 0.42 * (1.0 - smoothstep(0.45, 1.15, d));
    }
    return min(shade, 0.55);
}

/// The backdrop darkened by the shadows (over the dots and light pools, so the glass reads dark and deep).
static half4 backdrop(float2 p, SwiftUI::Layer layer, device const float *circles, int count) {
    return over(half4(0.0h, 0.0h, 0.0h, half(shadowAt(p, circles, count))), layer.sample(p));
}

constant half3 orange = half3(1.0h, 0.55h, 0.24h);

/// The orange ring of a checked bubble and its glow, at `p`.
static half4 ringAt(float2 p, device const float *circles, int count) {
    half4 color = half4(0.0h);
    for (int i = 0; i + 3 < count; i += 4) {
        float r = circles[i + 2];
        float amount = circles[i + 3];
        if (r < 0.5 || amount < 0.01) {
            continue;
        }
        float ringRadius = r * (1.0 + 0.16 * (1.0 - min(amount, 1.0))) - max(1.5, r * 0.022);
        float width = max(3.0, r * 0.045);
        float d = abs(length(p - float2(circles[i], circles[i + 1])) - ringRadius);
        float strength = clamp(amount, 0.0, 1.0);
        float line = (1.0 - smoothstep(width * 0.5 - 0.75, width * 0.5 + 0.75, d)) * strength;
        float glow = exp(-d / 7.0) * 0.55 * strength;
        half a = half(min(1.0, max(line, glow)));
        color = over(half4(orange * a, a), color);
    }
    return color;
}

[[ stitchable ]] half4 liquidGlass(float2 position, SwiftUI::Layer layer, device const float *circles, int count) {
    half4 ring = ringAt(position, circles, count);
    half4 outside = over(ring, backdrop(position, layer, circles, count));

    // The bubble under this pixel (bubbles never overlap; one pixel of margin for the antialiased edge).
    int hit = -1;
    for (int i = 0; i + 3 < count; i += 4) {
        float r = circles[i + 2];
        if (r < 0.5) {
            continue;
        }
        if (length(position - float2(circles[i], circles[i + 1])) < r + 1.0) {
            hit = i;
            break;
        }
    }
    if (hit < 0) {
        return outside;
    }

    float2 center = float2(circles[hit], circles[hit + 1]);
    float radius = circles[hit + 2];
    half checked = half(clamp(circles[hit + 3], 0.0, 1.0));
    float2 offset = position - center;
    float dist = length(offset);
    float n = dist / radius;

    // Lens.
    float rim = smoothstep(0.70, 1.0, n);
    float bend = 0.80 + 0.12 * n * n + 0.32 * rim;
    float split = 0.04 * rim;
    half4 green = backdrop(center + offset * bend, layer, circles, count);
    half4 red = backdrop(center + offset * (bend + split), layer, circles, count);
    half4 blue = backdrop(center + offset * (bend - split), layer, circles, count);
    half alpha = max(green.a, max(red.a, blue.a));
    half4 glass = half4(min(red.r, alpha), green.g, min(blue.b, alpha), alpha);

    // Body tint: a breath of white, turning orange as the item gets checked.
    half tintAlpha = mix(0.035h, 0.15h, checked);
    half3 tint = mix(half3(1.0h), orange, checked);
    glass = over(half4(tint * tintAlpha, tintAlpha), glass);

    // Thickness: the edge darkens inward.
    half shade = half(smoothstep(0.78, 1.0, n) * 0.26);
    glass = over(half4(0.0h, 0.0h, 0.0h, shade), glass);

    // Sheen across the top.
    float2 sheenCenter = center + float2(0.0, -0.48 * radius);
    float ellipse = length((position - sheenCenter) / float2(0.62 * radius, 0.30 * radius));
    float fade = clamp((position.y - (center.y - 0.80 * radius)) / (0.62 * radius), 0.0, 1.0);
    half sheen = half((1.0 - smoothstep(0.55, 1.0, ellipse)) * 0.22 * (1.0 - fade));
    glass = over(half4(sheen, sheen, sheen, sheen), glass);

    // Specular rim: a thin bright band, strongest toward the light (top left) and its reflection (bottom right).
    float2 direction = dist > 0.0 ? offset / dist : float2(0.0, -1.0);
    float2 light = normalize(float2(-0.6, -0.8));
    float key = pow(max(0.0, dot(direction, light)), 2.0);
    float bounce = pow(max(0.0, dot(direction, -light)), 3.0) * 0.6;
    float width = max(1.6, radius * 0.022);
    float band = smoothstep(radius - width * 1.8, radius - width * 0.5, dist) * (1.0 - smoothstep(radius - 0.6, radius + 0.4, dist));
    float glow = smoothstep(0.84, 1.0, n) * 0.10 * key;
    half spec = half(min(1.0, band * (0.2 + 0.85 * (key + bounce)) + glow));
    glass = over(half4(spec, spec, spec, spec), glass);

    glass = over(ring, glass);

    // Antialiased edge.
    float edge = smoothstep(radius - 1.0, radius + 0.5, dist);
    return mix(glass, outside, half(edge));
}
