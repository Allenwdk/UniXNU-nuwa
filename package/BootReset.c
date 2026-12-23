// SPDX-License-Identifier: BSD-2-Clause-Patent
// fuxi: boot watchdog sleep hooks for FuxiSleep.cpp (no UFS boot-log reset probe).

void
boot_reset_watchdog_ping(void)
{
}

int
boot_reset_watchdog_sleep_suspend(void)
{
	return 0;
}

void
boot_reset_watchdog_sleep_resume(void)
{
}
