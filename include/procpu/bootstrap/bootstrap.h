#ifndef BLUMIX_PROCPU_BOOTSTRAP_H
#define BLUMIX_PROCPU_BOOTSTRAP_H

/* Registered as an early Zephyr SYS_INIT before the official APP_CPU loader. */
int procpu_bootstrap_init(void);

#endif
