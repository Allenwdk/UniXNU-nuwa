// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host unit tests for package/FuxiTapToWakeCore.h.
#include <assert.h>
#include <stdio.h>
#include "../FuxiTapToWakeCore.h"

int main(void) {
    fuxi_ttw_state_t st;
    fuxi_ttw_init(&st, 1u);

    // 1. Awake touches pass through normally.
    assert(fuxi_ttw_on_touch(&st, 0u, 1u, 1000000000ULL) == FUXI_TTW_PASS_THROUGH);
    assert(st.wake_pulses == 0u);
    assert(st.suppressed_reports == 0u);

    // 2. Display sleeps while a finger is still touching; lifting it does not wake.
    fuxi_ttw_on_display_power(&st, 0u, 2000000000ULL, 1u);
    assert(fuxi_ttw_on_touch(&st, 1u, 1u, 2100000000ULL) == FUXI_TTW_SUPPRESS);
    assert(fuxi_ttw_on_touch(&st, 1u, 0u, 2200000000ULL) == FUXI_TTW_SUPPRESS);

    // 3. Touch inside 600 ms grace period after sleep is suppressed.
    assert(fuxi_ttw_on_touch(&st, 0u, 1u, 2500000000ULL) == FUXI_TTW_SUPPRESS);
    assert(fuxi_ttw_on_touch(&st, 1u, 0u, 2550000000ULL) == FUXI_TTW_SUPPRESS);
    assert(st.wake_pulses == 0u);

    // 4. Multi-finger (0 -> 2) is suppressed; clean single-finger tap after grace triggers WAKE.
    assert(fuxi_ttw_on_touch(&st, 0u, 2u, 2700000000ULL) == FUXI_TTW_SUPPRESS);
    assert(fuxi_ttw_on_touch(&st, 2u, 0u, 2750000000ULL) == FUXI_TTW_SUPPRESS);
    assert(fuxi_ttw_on_touch(&st, 0u, 1u, 2800000000ULL) == FUXI_TTW_WAKE);
    assert(st.wake_pulses == 1u);

    // 5. Held finger (1 -> 1) and rapid second tap within 1200 ms debounce do NOT double-wake.
    assert(fuxi_ttw_on_touch(&st, 1u, 1u, 2850000000ULL) == FUXI_TTW_SUPPRESS);
    assert(fuxi_ttw_on_touch(&st, 1u, 0u, 2900000000ULL) == FUXI_TTW_SUPPRESS);
    assert(fuxi_ttw_on_touch(&st, 0u, 1u, 3500000000ULL) == FUXI_TTW_SUPPRESS);
    assert(st.wake_pulses == 1u);

    // 6. After 1200 ms cooldown (if display somehow stayed off), a fresh tap can wake again.
    assert(fuxi_ttw_on_touch(&st, 1u, 0u, 3600000000ULL) == FUXI_TTW_SUPPRESS);
    assert(fuxi_ttw_on_touch(&st, 0u, 1u, 4100000000ULL) == FUXI_TTW_WAKE);
    assert(st.wake_pulses == 2u);

    // 7. Display wakes -> normal multitouch resumes immediately.
    fuxi_ttw_on_display_power(&st, 1u, 4200000000ULL, 0u);
    assert(fuxi_ttw_on_touch(&st, 0u, 1u, 4300000000ULL) == FUXI_TTW_PASS_THROUGH);

    // 8. Disabled mode still suppresses asleep touches without waking.
    fuxi_ttw_init(&st, 0u);
    fuxi_ttw_on_display_power(&st, 0u, 1000000000ULL, 0u);
    assert(fuxi_ttw_on_touch(&st, 0u, 1u, 3000000000ULL) == FUXI_TTW_SUPPRESS);
    assert(st.wake_pulses == 0u);

    printf("fuxi_ttw_host: PASS\n");
    return 0;
}
