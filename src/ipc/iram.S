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
		mov a13, a2
		l32r a10, .Lq0_data
		l32r a11, .Lq0_head
		l32r a12, .Lq0_tail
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
		l32r a10, .Lq0_data
		l32r a11, .Lq0_head
		l32r a12, .Lq0_tail
		movi a13, 1
		slli a13, a13, IPC_QUEUE_LOG2
		addi a13, a13, -1
		call8 .Lipc_pop
		mov a2, a10
		retw


	.align 4


	.global esp_to_snes_free
	.type esp_to_snes_free,@function
	esp_to_snes_free:
		entry a1, 16
		l32r a10, .Lq0_head
		l32r a11, .Lq0_tail
		movi a12, 1
		slli a12, a12, IPC_QUEUE_LOG2
		call8 .Lipc_free
		mov a2, a10
		retw


	.align 4


	.global snes_to_esp_push
	.type snes_to_esp_push,@function
	snes_to_esp_push:
		entry a1, 16
		mov a13, a2
		l32r a10, .Lq1_data
		l32r a11, .Lq1_head
		l32r a12, .Lq1_tail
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
		l32r a10, .Lq1_data
		l32r a11, .Lq1_head
		l32r a12, .Lq1_tail
		movi a13, 1
		slli a13, a13, IPC_QUEUE_LOG2
		addi a13, a13, -1
		call8 .Lipc_pop
		mov a2, a10
		retw


	.align 4


	.global snes_to_esp_free
	.type snes_to_esp_free,@function
	snes_to_esp_free:
		entry a1, 16
		l32r a10, .Lq1_head
		l32r a11, .Lq1_tail
		movi a12, 1
		slli a12, a12, IPC_QUEUE_LOG2
		call8 .Lipc_free
		mov a2, a10
		retw


	.align 4



	.Lipc_push:
		entry a1, 16
		memw
		l32i a7, a4, 0
		l32i a8, a3, 0
		sub a8, a7, a8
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


	.align 4


	.Lipc_free:
		entry a1, 16
		memw
		l32i a5, a2, 0
		l32i a6, a3, 0
		sub a6, a6, a5
		sub a2, a4, a6
		retw


