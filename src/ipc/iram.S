/*
; iram.S
;
; All labels placed here are in IRAM which is a segment from DOIT ESP32 DevKit1's SRAM.
; Each image of the AMP archicteture links its own copy of the routines into its IRAM segment
;
; ESP32 give to us 16 registers from a0 to a15.
; a0...a7 are shared with parent routine (using call8, GCC pattern).
; a8...15 are shared with child rountine (using call8, GCC pattern).
;
; In this file the following pattern is used:
; 
; Global routine (parent):
;    a0 - internal (retw).
;    a1 - internal (stack).
;    a2 - argument from C & return to C.
;    a3 - long argument from C (64 bit).
;    a4...a7 - not used.
;    a8...a9 - child internal (may corrupt).
;    a10 - always receive the argument from child.
;    a11...a15 - general registers to send to child routine.
;
;    Default usage of general registers (optional):
;    a11 -> circular-array address
;    a12 -> head (start)
;    a13 -> tail (end)
;    a14 -> capacity of array - 1 (always 4095 (4096-1))
;    a15 -> value to be pushed or Null.
;
; Child routine:
;    a0 - internal (retw).
;    a1 - internal (stack).
;    a2 - return to parent.
;    a3...a7 - general information from parent.
;    a8...a15 - private registers to manipulate general data.
;
;    Child -> Parent
;    a3    -> a11
;    a4    -> a12
;    a5    -> a13
;    a6    -> a14
;    a7    -> a15
;
*/

#include <ipc/ipc.h>

.section IPC_IRAM_SECTION,"ax",@progbits

	.literal_position


	.align 4


	.Lq0_data:
		.word esp_to_snes_data

	.Lq0_head:
		.word esp_to_snes_head

	.Lq0_tail:
		.word esp_to_snes_tail

	.Lq1_data:
		.word snes_to_esp_data

	.Lq1_head:
		.word snes_to_esp_head

	.Lq1_tail:
		.word snes_to_esp_tail


	.align 4


	.global esp_to_snes_push
	.type esp_to_snes_push,@function
	esp_to_snes_push:
		entry a1, 16

		mov a15, a2

		l32r a11, .Lq0_data
		l32r a12, .Lq0_head
		l32r a13, .Lq0_tail

		movi a14, 1
		slli a14, a14, IPC_QUEUE_LOG2
		addi a14, a14, -1

		call8 .Lipc_push

		mov a2, a10
		retw


	.align 4


	.global esp_to_snes_pop
	.type esp_to_snes_pop,@function
	esp_to_snes_pop:
		entry a1, 16

		l32r a11, .Lq0_data
		l32r a12, .Lq0_head
		l32r a13, .Lq0_tail

		movi a14, 1
		slli a14, a14, IPC_QUEUE_LOG2
		addi a14, a14, -1

		call8 .Lipc_pop

		mov a2, a10
		retw


	.align 4


	.global snes_to_esp_push
	.type snes_to_esp_push,@function
	snes_to_esp_push:
		entry a1, 16

		mov a15, a2

		l32r a11, .Lq1_data
		l32r a12, .Lq1_head
		l32r a13, .Lq1_tail

		movi a14, 1
		slli a14, a14, IPC_QUEUE_LOG2
		addi a14, a14, -1

		call8 .Lipc_push

		mov a2, a10
		retw


	.align 4


	.global snes_to_esp_pop
	.type snes_to_esp_pop,@function
	snes_to_esp_pop:
		entry a1, 16

		l32r a11, .Lq1_data
		l32r a12, .Lq1_head
		l32r a13, .Lq1_tail

		movi a14, 1
		slli a14, a14, IPC_QUEUE_LOG2
		addi a14, a14, -1

		call8 .Lipc_pop

		mov a2, a10
		retw


	.align 4


	.Lipc_push:
		entry a1, 16
;--------------------------------------------------------
; PAREI AQUI!!!!!!!!!!!!!!!!!!!!!!!!!!
;---------------------------------------------------------
		l32i a12, a4, 0
		l32i a11, a3, 0

		sub a8, a12, a11
		movi a9, 1
		slli a9, a9, IPC_QUEUE_LOG2
		bgeu a8, a9, .Lipc_full
		and a8, a7, a6
		slli a8, a8, 1
		add a8, a2, a8
		s16i a5, a8, 0
		memw
		addi a7, a7, 1
		s32i a7, a4, 0
		memw
		movi a2, 0
		retw


	.align 4


	.Lipc_full:
		movi a2, 1
		retw


	.align 4


	.Lipc_pop:
		entry a1, 16
		memw
		l32i a7, a3, 0
		l32i a8, a4, 0
		beq a7, a8, .Lipc_empty
		and a8, a7, a5
		slli a8, a8, 1
		add a8, a2, a8
		l16ui a2, a8, 0
		memw
		addi a7, a7, 1
		s32i a7, a3, 0
		memw
		retw


	.align 4


	.Lipc_empty:
		movi a2, 0
		retw
