.section .ipc_shared.init,"aw",@nobits

	.align 4


	.global ipc_init_magic
	ipc_init_magic:
    		.space 4


.section .ipc_shared.q0,"aw",@nobits

	.align 4


	.global esp_to_snes_head
	esp_to_snes_head:
		.space 4


	.global esp_to_snes_tail
	esp_to_snes_tail:
		.space 4


	.global esp_to_snes_data
	esp_to_snes_data:
		.space 8192


.section .ipc_shared.q1,"aw",@nobits

	.align 4


	.global snes_to_esp_head
	snes_to_esp_head:
		.space 4


	.global snes_to_esp_tail
	snes_to_esp_tail:
		.space 4


	.global snes_to_esp_data
	snes_to_esp_data:
		.space 8192

