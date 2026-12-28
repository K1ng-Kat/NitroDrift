#pragma once
// Distances along camera -Z in metres. Keep more samples near the car.
static inline float ndSliceZ(float i) {
    return 3.25 + i * (0.48 + i * 0.032);
}
