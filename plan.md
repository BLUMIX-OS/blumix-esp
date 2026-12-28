# Plano de emulação UART0 + GPIO/SNES no QEMU (Blumix ESP)

> Status: **somente planejamento**. Nenhum arquivo de código-fonte, build ou emulação foi alterado nesta etapa; apenas este `plan.md` foi criado.
>
> **Premissa obrigatória:** o código em `src/` deve ser exatamente o mesmo para hardware real e para QEMU. O teste se adapta ao firmware, e não o contrário. **Sem mailbox em DRAM, sem `#ifdef CONFIG_QEMU` no `src/`, sem backend alternativo de GPIO no firmware.**

## 1. Objetivo

Permitir testar o firmware Blumix ESP no QEMU como se fosse o ambiente de produção, com dois canais independentes:

1. **UART0 / console (`blumix.py`)**
   - Receber no Python tudo que o firmware escreve via `printk`/console (saída UART0).
   - Enviar bytes pelo Python para o firmware (entrada UART0 / RX).
   - Monitorar e interagir pela porta TCP `127.0.0.1:5555`.

2. **GPIO / interface SNES (`snes.py`)**
   - Acessar **diretamente os registradores GPIO do ESP32 emulados pelo QEMU**, como a SNES faria nos pinos físicos.
   - Enviar para a emulação um valor de **2 bits (`0bXX`)** representando `CLOCK` e `LATCH`.
   - Receber de volta **1 bit (`0bX`)** representando `DATA`.
   - Monitorar e interagir por uma porta separada da UART0.

## 2. Mapeamento de pinos (VSPI / SNES)

Conforme `docs/gpio_and_llc.md`, o hardware usa:

| Sinal SNES | GPIO ESP32 | Direção vista pelo ESP32 | Registrador/bit |
|---|---:|---|---|
| CLOCK | GPIO18 | Entrada | `GPIO_IN_REG` bit 18 |
| DATA | GPIO19 | Saída | `GPIO_OUT_REG` / `GPIO_ENABLE_REG` bit 19 (loopback em `GPIO_IN` bit 19) |
| LATCH | GPIO23 | Entrada | `GPIO_IN_REG` bit 23 |

Definição lógica do protocolo Python ↔ emulação:

- `0bXX` enviado pelo `snes.py`:
  - bit 0 = `CLOCK` → GPIO18
  - bit 1 = `LATCH` → GPIO23
- `0bX` recebido pelo `snes.py`:
  - bit 0 = `DATA` → GPIO19

Como os pinos não são contíguos, o `snes.py` faz a tradução:

```python
# entrada lógica 2 bits -> bits físicos do GPIO_IN
gpio_in_external = ((v & 0b01) << 18) | (((v >> 1) & 0b01) << 23)

# saída física do GPIO -> bit lógico DATA
data_bit = (gpio_in >> 19) & 0b01   # ou (gpio_out >> 19) & 0b01
```

## 3. Estrutura atual do projeto (relevante)

- Firmware Zephyr em `src/main.c`: atualmente apenas imprime `Hello World!`.
- `CMakeLists.txt`: inclui todos os `.c/.h` de `src/` e contém as linhas de `QEMU_EXTRA_FLAGS` adicionadas com:
  - `-chardev socket,id=uart0,host=127.0.0.1,port=5555,server=on,wait=off`
  - `-serial chardev:uart0`
  - `-qtest tcp:127.0.0.1:5556,server,nowait`
- `Makefile`:
  - `build` gera `build-qemu/` para `doit_esp32_devkit_v1/esp32/procpu`.
  - `qemu-image` cria `build-qemu/flash_image.bin` a partir de `build-qemu/zephyr/zephyr.bin`.
  - `run` executa `qemu-system-xtensa -nographic -machine esp32 -drive ...` diretamente, **sem** usar as flags de `CMakeLists.txt`.
- `boards/qemu.conf`: configuração extra usada só no build QEMU (ex.: `CONFIG_SOC_ESP32_USE_UNSUPPORTED_REVISION=y`).
- `emulation/blumix.py` e `emulation/snes.py`: arquivos vazios neste momento.
- `prj.conf`: `CONFIG_GPIO=y`, `CONFIG_PRINTK=y`, `CONFIG_BOOT_BANNER=n`.
- Device tree/build atual: console em `uart0` (`0x3ff40000`), GPIO `gpio0` em `0x3ff44000`; GPIOs 18/19/23 não estão reservados pela placa.

## 4. Achados importantes sobre o QEMU instalado

### 4.1 As flags atuais de `CMakeLists.txt` não chegam ao `make run`

- O `Makefile` chama o QEMU diretamente no target `run`, sem repassar `QEMU_EXTRA_FLAGS`.
- O caminho `espressif_qemu.cmake` do Zephyr usa `ESPRESSIF_QEMU_EXTRA_FLAGS` / variável de ambiente `QEMU_EXTRA_FLAGS`; a placa `doit_esp32_devkit_v1` também não está com `CONFIG_ESPRESSIF_QEMU_TARGET=y`.
- Portanto, as flags precisam ir na linha de comando real do QEMU usada no `Makefile`/lançador.

### 4.2 Controle do QEMU: GDB direto (não `-qtest`)

- O `-qtest` é interface de teste de baixo nível e não foi adequado para rodar a emulação em tempo real; nos testes iniciais interferiu no fluxo de boot/execução.
- O caminho escolhido é **GDB remote** (`-gdb tcp:127.0.0.1:5557,server=on,wait=off` ou `-s` na porta 1234), acessando os endereços físicos dos registradores.
- Foi validado que escrita/leitura de memória via GDB remote funciona no QEMU (via RSP `M`/`m` e MI `-data-write-memory-bytes` / `-data-read-memory-bytes`).
- O `-monitor unix:...` fica opcional para depuração (`info status`, `xp`, etc.); o monitor HMP padrão não tem comando genérico de escrita de memória.
- Observação prática: no GDB Xtensa testado, o comando CLI `set {unsigned int}...` falhou com `Register 157 is not available`; o caminho MI `-data-write-memory-bytes` (usado pelo exemplo com `pygdbmi`) funcionou. O plano deve usar MI/RSP.

### 4.3 O modelo `esp32.gpio` do QEMU instalado está inoperante

Análise do binário `/usr/local/bin/qemu-system-xtensa` (9.2.2 Espressif) e do código do Espressif QEMU:

- Em `hw/gpio/esp32_gpio.c`, o `esp32_gpio_init()` só inicializa `strap_offset = 0x38`; os campos `out_off`, `out_w1ts_off`, `out_w1tc_off`, `enable_off`, `enable_w1ts_off`, `enable_w1tc_off` e `in_off` ficam `0`.
- Como os handlers testam `if (offset != 0 && addr == offset)`, **qualquer escrita MMIO nos registradores GPIO é ignorada** e as leituras retornam `0`.
- Confirmado na prática: escrever/ler `0x3ff44004` (`GPIO_OUT`), `0x3ff44020` (`GPIO_ENABLE`), `0x3ff4403c` (`GPIO_IN`) via GDB/qtest retorna sempre `0`.
- O IO_MUX (`0x3ff49000`) aparece no `info mtree` como `unimplemented-device`, não como a região `iomux` do modelo GPIO.
- Fórmula atual de leitura de `GPIO_IN`:
  `(gpio_out & gpio_enable) | (gpio_pullup & ~gpio_enable)`.
  Não existe campo para o teste injetar o nível externo dos pinos de entrada.
- Conclusão: **para ter acesso direto e funcional à GPIO no QEMU, é necessário corrigir/compilar o QEMU** (ou usar uma versão corrigida). Sem isso, escrever diretamente em `0x3FF4403C` ou `0x3FF44004` não funciona, independentemente de GDB/monitor/qtest.

### 4.4 UART0 no QEMU

- `serial0` do QEMU corresponde ao `uart0` do Zephyr (`0x3ff40000`) e pode ser ligada ao socket TCP via `-chardev socket,... -serial chardev:uart0`.
- Saída do firmware (`printk`/console) chega ao socket TCP; bytes enviados pelo socket entram no FIFO RX da UART emulada e são lidos pelo firmware com a API normal do Zephyr (`uart_poll_in` etc.).
- Atenção: com `wait=off`, se nenhum cliente TCP estiver conectado quando o firmware escrever, o chardev não está aberto e o FIFO de TX é drenado/descartado. Logs iniciais podem se perder se o `blumix.py` conectar atrasado.
  - Estratégia: conectar o `blumix.py` antes de o firmware começar a imprimir, usar um lançador que conecte imediatamente, ou avaliar `wait=on` (QEMU espera um cliente conectar antes de prosseguir).

## 5. Arquitetura proposta

### 5.1 Portas e papéis

| Canal | Transporte | Porta/socket | Script Python | Firmware (`src/` igual ao de produção) |
|---|---|---|---|---|
| UART0 console | TCP (`-chardev socket` + `-serial chardev:uart0`) | `127.0.0.1:5555` | `emulation/blumix.py` | `printk` para TX; `uart_poll_in` para RX |
| GPIO/SNES | GDB remote do QEMU (`-gdb tcp:127.0.0.1:5557,...`) | `127.0.0.1:5557` | `emulation/snes.py` | Driver GPIO normal do Zephyr nos registradores reais do ESP32 |
| Monitor (opcional) | Unix socket (`-monitor unix:...`) | ex.: `/tmp/blumix-mon.sock` | debug/testes | — |

Remover o `-qtest` da invocação principal.

### 5.2 Acesso direto à GPIO: habilitar GPIO MMIO + IO_MUX no QEMU

O teste precisa enxergar o firmware usando os **registradores GPIO reais do ESP32** e o **IO_MUX real** (para o pino mux/pull-up/pull-down configurado pelo driver do Zephyr), sem alterar uma linha de `src/`. Para isso, aplicar um patch no modelo `esp32.gpio` do QEMU e compilar um binário local do QEMU Espressif.

Patch necessário em `hw/gpio/esp32_gpio.c`, `hw/gpio/esp32_gpio.h` e `hw/xtensa/esp32.c`:

1. **Habilitar o GPIO MMIO completo** inicializando os offsets dos registradores em `esp32_gpio_init()`:
   ```c
   s->out_off          = 0x04; // GPIO_OUT_REG
   s->out_w1ts_off     = 0x08; // GPIO_OUT_W1TS_REG
   s->out_w1tc_off     = 0x0c; // GPIO_OUT_W1TC_REG
   s->enable_off       = 0x20; // GPIO_ENABLE_REG
   s->enable_w1ts_off  = 0x24; // GPIO_ENABLE_W1TS_REG
   s->enable_w1tc_off  = 0x28; // GPIO_ENABLE_W1TC_REG
   s->in_off           = 0x3c; // GPIO_IN_REG
   ```
   - manter o alias APB já criado por `esp32_soc_add_periph_device` (`0x60004000`).
   - garantir que `GPIO_OUT`, `GPIO_OUT_W1TS`, `GPIO_OUT_W1TC`, `GPIO_ENABLE`, `GPIO_ENABLE_W1TS`, `GPIO_ENABLE_W1TC`, `GPIO_IN` e `GPIO_STRAP` leiam/escrevam conforme o mapa real do ESP32.
   - o modelo atual já implementa W1TS/W1TC e enable; só estavam inativos porque os offsets ficavam `0`.

2. **Permitir que o teste injete o nível externo dos pinos de entrada** (equivalente à SNES dirigindo CLOCK/LATCH):
   - adicionar um campo no estado do GPIO, ex.: `uint32_t gpio_in_external;` (ou `gpio_in_pad`);
   - em `esp32_gpio_write()`, quando `addr == s->in_off`, armazenar o valor em `gpio_in_external` (na prática o teste escreve nesse registrador os bits dos pinos de entrada, 18 e 23);
   - em `esp32_gpio_read()` para `s->in_off`, retornar a combinação:
     ```c
     // Saída habilitada faz loopback do próprio output; entrada lê o nível externo injetado
     r = (s->gpio_out & s->gpio_enable)
       | (s->gpio_in_external & ~s->gpio_enable);
     ```
     Se o pino de entrada não estiver sendo dirigido pelo teste, usar o pull-up/pull-down do IO_MUX como fallback (ou simplesmente manter 0 quando `gpio_pullup` não estiver setado). O importante: bits 18/23 refletem exatamente o `0bXX` enviado pelo `snes.py`; bit 19 reflete o que o firmware escreve em `GPIO_OUT`.
   - assim, pinos configurados como saída (GPIO19) continuam refletindo `GPIO_OUT`/`GPIO_ENABLE`; pinos configurados como entrada (GPIO18/23) refletem o nível injetado pelo teste.

3. **Habilitar e mapear o IO_MUX** (`s->iomux`):
   - o modelo já tem `iomux_ops`/`s->iomux` em `esp32_gpio.c`, mas o `esp32_soc_realize()` em `hw/xtensa/esp32.c` só mapeia a região 0 (`iomem`) do GPIO e ainda registra um `unimplemented-device` em `DR_REG_IO_MUX_BASE` (`0x3ff49000`, alias APB `0x60009000`).
   - mapear `sysbus_mmio_get_region(SYS_BUS_DEVICE(&s->gpio), 1)` em `DR_REG_IO_MUX_BASE` (`0x3ff49000`, tamanho compatível com o mapa real, ex.: 0x200/0x1000) e no alias APB (`0x60009000`), removendo ou sobrepondo o `esp32.iomux` unimplemented.
   - alinhar a indexação dos registradores de IO_MUX ao mapa real do ESP32 usado pelo `gpio_ll_func_sel()` do Zephyr/HAL (confirmar os offsets em `soc/io_mux_reg.h`; não assumir cegamente `pin = addr / 4` se o primeiro GPIO tem offset próprio).
   - armazenar/ler todos os campos relevantes do IO_MUX (`MCU_SEL`, `FUN_IE`, `FUN_PU`, `FUN_PD`, `FUN_DRV`, etc.); atualizar `gpio_pullup` a partir do bit `FUN_PU` (bit 8) e modelar `gpio_pulldown` a partir de `FUN_PD` (bit 7).
   - com isso, `gpio_pin_configure()`/pinctrl do Zephyr grava no IO_MUX normalmente, o valor é lido de volta pelo firmware/depurador e o IO_MUX fica acessível via GDB em `0x3ff49000...` para inspeção e, se necessário, controle do pull-up.

> Observação de fidelidade: no hardware real `GPIO_IN_REG` é somente leitura; escrever nele é apenas o mecanismo do **adaptador de teste** para simular o nível elétrico externo nos pads. O firmware continua lendo `GPIO_IN` pelo driver GPIO do Zephyr exatamente como em produção. Nenhum código de `src/` conhece esse mecanismo.
>
> Com o IO_MUX habilitado, o `gpio_pin_configure()` do Zephyr também passa a funcionar de forma fiel (seleção de função GPIO, `FUN_IE`, pull-up/pull-down). O `snes.py` pode usar tanto a injeção direta em `GPIO_IN` (`0x3FF4403C`) quanto, se desejado, alternar o bit `FUN_PU` do IO_MUX dos pinos 18/23 para representar nível alto/baixo.

Construção do QEMU corrigido:

- Guardar o patch versionado no repositório, ex.: `emulation/qemu/patches/esp32_gpio_direct_io.patch`.
- Clonar/baixar o source do Espressif QEMU (tag correspondente à 9.2.2 ou `esp-develop`), aplicar o patch e compilar fora do build padrão, ex.: em `~/.cache/blumix-qemu` ou `build-qemu-src/` ignorado pelo git.
- Adicionar um alvo no `Makefile` (ex.: `qemu-patched`/`setup-qemu`) que verifica/compila o binário local e ajustar `QEMU_XTENSA` para apontá-lo por padrão no `run`.
- Não é necessário alterar `src/` nem adicionar Kconfig de emulação.

### 5.3 Fluxo de sinais no teste com GPIO direto

1. Firmware (código de produção, inalterado para QEMU):
   - configura GPIO18 e GPIO23 como entrada via `gpio_pin_configure(... GPIO_INPUT ...)`;
   - configura GPIO19 como saída via `gpio_pin_configure(... GPIO_OUTPUT ...)`;
   - lê `CLOCK`/`LATCH` com `gpio_pin_get(...)` (que lê `GPIO_IN_REG` nos bits 18/23);
   - escreve `DATA` com `gpio_pin_set(...)` (que escreve `GPIO_OUT/W1TS/W1TC` e `GPIO_ENABLE` no bit 19).

2. `snes.py` (adaptador de teste):
   - acessa diretamente `0x3FF4403C` (`GPIO_IN_REG`) via GDB MI:
     - escreve o padrão externo de 2 bits mapeado para os bits 18 e 23;
     - lê `GPIO_IN` (ou `GPIO_OUT` em `0x3FF44004`) e extrai o bit 19 como `DATA`.
   - Pode manter o último valor dos bits de entrada e atualizar só os bits 18/23:
     ```python
     reg = (reg & ~((1 << 18) | (1 << 23))) | gpio_in_external
     ```
   - Para `0bXX` enviado, retorna `0bX` lido do bit 19.
   - Usa GDB MI (`pygdbmi` ou cliente RSP próprio) com o ELF carregado (`build-qemu/zephyr/zephyr.elf`) e sessão persistente para evitar lag de reconexão a cada bit.
   - Também aceita o formato de teste em batch tipo `xtensa-esp32-elf-gdb -batch -x teste_gpio.py build-qemu/zephyr/zephyr.elf` para sequências roteirizadas.

3. Resultado: o firmware roda exatamente o mesmo código binário/lógico que rodaria no ESP32 real; o `snes.py` simula os níveis elétricos dos pinos VSPI via os registradores do GPIO emulado.

## 6. Plano de implementação (para etapa seguinte, ainda não executar)

### 6.1 Patch e build do QEMU

1. Criar patch em `emulation/qemu/patches/esp32_gpio_direct_io.patch` contendo:
   - inicialização dos offsets de registrador no `esp32_gpio_init` (GPIO_OUT/OUT_W1TS/OUT_W1TC/ENABLE/ENABLE_W1TS/ENABLE_W1TC/IN);
   - campo de entrada externa e escrita em `GPIO_IN` / leitura combinada no `esp32_gpio_read`;
   - mapeamento da região `s->iomux` em `DR_REG_IO_MUX_BASE` (`0x3ff49000`) e no alias APB (`0x60009000`), removendo/sobrescrevendo o `unimplemented-device` `esp32.iomux`;
   - correção da indexação do IO_MUX para os offsets reais do ESP32 (o modelo atual usa `addr / 4`; os registradores reais ficam em `0x3FF49070` para GPIO18, `0x3FF49074` para GPIO19 e `0x3FF4908C` para GPIO23, então é preciso usar a tabela/offsets reais em vez de `addr/4`);
   - leitura/escrita completos dos campos de IO_MUX usados pelo Zephyr/HAL (`MCU_SEL`, `FUN_IE`, `FUN_PU`, `FUN_PD`, `FUN_DRV`), refletindo `FUN_PU`/`FUN_PD` em `gpio_pullup`/`gpio_pulldown`.
2. Criar script/alvo de build do QEMU corrigido:
   - baixar source Espressif QEMU na versão compatível com o binário atual (ou fixar um commit/tag);
   - aplicar patch;
   - compilar `qemu-system-xtensa`;
   - verificar suporte a `-machine esp32`.
3. Ajustar `Makefile` para usar o binário corrigido em `QEMU_XTENSA` (mantendo possibilidade de sobrescrever pela linha de comando).

### 6.2 Firmware de exemplo (`src/main.c`) — código de produção

- Nenhuma modificação condicional para QEMU; o mesmo `src/` é usado nos dois builds.
- Exemplo “foo”:
  - obter `gpio0` e configurar GPIO18/GPIO23 como entrada e GPIO19 como saída via API padrão do Zephyr;
  - obter `uart0`/console e implementar loop de teste:
    - `printk("blumix ready\n")`;
    - ler UART0 com `uart_poll_in` e responder/ecoar (ex.: `PING\n` → `PONG\n` ou eco);
    - ler os 2 bits de entrada (GPIO18/23) com `gpio_pin_get` e escrever o bit de saída (GPIO19) com `gpio_pin_set` conforme uma regra simples de teste (ex.: refletir um padrão ou implementar um shift/latch mínimo para validar o caminho).
- Os pinos e a lógica devem ser os mesmos que a versão de produção usará; o teste apenas observa o resultado.

### 6.3 `emulation/blumix.py` — UART0

- Conectar em `127.0.0.1:5555` com retry.
- Thread de leitura ou `select` para imprimir continuamente a saída UART0 recebida.
- Permitir input do terminal e enviar bytes/linhas para a UART0 do firmware.
- Modo scriptado opcional para validação de saída esperada (ex.: enviar `PING\n`, aguardar `PONG\n`).
- Documentar a necessidade de conectar antes do boot (ou usar `wait=on`/lançador) para não perder os primeiros bytes.

### 6.4 `emulation/snes.py` — GPIO direto via GDB

- Dependência: adicionar `pygdbmi` ao `requirements.txt` (não está instalado no venv atual), ou implementar cliente RSP mínimo; recomendado `pygdbmi` para MI.
- Iniciar GDB com o ELF do firmware:
  - `GdbController(command=[gdb_xtensa, "--interpreter=mi3", "build-qemu/zephyr/zephyr.elf"])`
  - ou modo batch `gdb_xtensa -batch -x teste_gpio.py build-qemu/zephyr/zephyr.elf`.
- Conectar ao QEMU: `-target-select remote 127.0.0.1:5557`.
- Endereços diretos usados:
  - `GPIO_IN_REG  = 0x3FF4403C`
  - `GPIO_OUT_REG = 0x3FF44004`
  - (`GPIO_ENABLE_REG = 0x3FF44020` se necessário para diagnóstico)
- Funções:
  - `send_2bits(0bXX)` → atualiza bits 18 (CLOCK) e 23 (LATCH) em `GPIO_IN_REG` via `-data-write-memory-bytes`;
  - `read_data_bit()` → lê `GPIO_IN_REG`/`GPIO_OUT_REG` via `-data-read-memory-bytes`, retorna `(valor >> 19) & 1`;
  - CLI interativa (`input("0bXX> ")`) e modo scriptado com valores esperados.
- Manter a sessão GDB persistente para reduzir latência; definir transições de execução (`-exec-continue`/interrupção) e deixar claro que o foco inicial é validação funcional, não timing preciso da SNES.
- Se usar GDB com ELF, aproveitar os símbolos apenas para debug; o acesso é aos endereços físicos dos registradores, não a variáveis do firmware.

### 6.5 Invocação do QEMU (`Makefile` / lançador)

- Corrigir o target `run` do `Makefile` e/ou criar script `emulation/run_qemu.py` com algo como:

```text
qemu-system-xtensa \
  -display none \
  -machine esp32 \
  -drive file=build-qemu/flash_image.bin,if=mtd,format=raw \
  -chardev socket,id=uart0,host=127.0.0.1,port=5555,server=on,wait=off \
  -serial chardev:uart0 \
  -gdb tcp:127.0.0.1:5557,server=on,wait=off \
  -monitor unix:/tmp/blumix-mon.sock,server=on,wait=off
```

- Remover `-qtest` da linha principal.
- Variáveis configuráveis no `Makefile`: `QEMU_UART_PORT`, `QEMU_GDB_PORT`, `QEMU_MON_SOCK`.
- Remover socket antigo do monitor antes de iniciar, se necessário.
- Garantir `qemu-image` atualizado com o `zephyr.bin` atual antes do `run` (no estado atual `build-qemu/flash_image.bin` pode estar defasado em relação a `build-qemu/zephyr.bin`).
- Limpar/realocar as linhas de `QEMU_EXTRA_FLAGS` em `CMakeLists.txt` para não manter configuração morta.

## 7. Roteiro de testes esperados (após implementar)

1. Compilar QEMU corrigido (`make qemu-patched` ou equivalente) e conferir que:
   - `0x3FF44004/0x3FF44020/0x3FF4403C` (GPIO MMIO) respondem a leituras/escritas, incluindo W1TS/W1TC;
   - `0x3FF49070/0x3FF49074/0x3FF4908C` (IO_MUX de GPIO18/19/23) respondem a leituras/escritas e que os campos `FUN_IE`/`FUN_PU`/`FUN_PD`/`MCU_SEL` são preservados;
   - `gpio_pin_configure()` do Zephyr grava no IO_MUX e o valor é lido de volta via GDB.
2. `make qemu-image`.
3. Subir QEMU com o comando novo.
4. Iniciar `emulation/blumix.py`:
   - verificar recebimento de `"blumix ready"` / `printk`;
   - enviar `PING\n` e validar `PONG\n` (ou eco definido).
5. Iniciar `emulation/snes.py`:
   - para entradas `0b00`, `0b01`, `0b10`, `0b11`, confirmar que o firmware lê exatamente os bits correspondentes em GPIO18/23;
   - confirmar que o bit `DATA` lido do GPIO19 corresponde à regra implementada no firmware;
   - testar uma sequência de latch + clocks de 16 bits comparando com o valor esperado no Python.
6. Confirmar UART0 (5555) e GPIO/GDB (5557) funcionando simultaneamente e de forma independente.

## 8. Arquivos previstos para a implementação futura

- `emulation/qemu/patches/esp32_gpio_direct_io.patch` (correção do modelo GPIO do QEMU: GPIO MMIO + IO_MUX)
- script/alvo de build do QEMU corrigido (ex.: `emulation/build_qemu.sh` + alvo no `Makefile`)
- `Makefile` (flags do QEMU corrigido, portas, execução, `qemu-image`)
- `CMakeLists.txt` (remover/reorganizar flags de QEMU não usadas)
- `src/main.c` (exemplo funcional produção: UART0 + GPIO, sem código específico de QEMU)
- `emulation/blumix.py` (UART0 TCP)
- `emulation/snes.py` (GPIO direto via GDB: `0bXX` entrada ↔ `0bX` saída)
- `requirements.txt` (adicionar `pygdbmi`, se adotado)

## 9. Decisões recomendadas (defaults do plano)

- **GPIO em QEMU:** corrigir/compilar o QEMU Espressif com o patch no `esp32_gpio`/`esp32.c` para: offsets válidos do GPIO MMIO; injeção de nível externo em `GPIO_IN`; mapeamento e indexação correta do IO_MUX (`0x3FF49070`/`0x3FF49074`/`0x3FF4908C` etc.) com `FUN_PU`/`FUN_PD`/`FUN_IE`/`MCU_SEL`; acesso direto aos registradores reais (`0x3FF4403C`, `0x3FF44004`, `0x3FF44020`, W1TS/W1TC e IO_MUX).
- **Firmware:** `src/` 100% igual entre produção e emulação; sem mailbox, sem Kconfig de emulação, sem `#ifdef` de QEMU no código da aplicação.
- **Comunicação GPIO:** GDB remote/MI com sessão persistente; não usar `-qtest`.
- **UART0:** TCP `127.0.0.1:5555` via `-chardev socket` + `-serial chardev:uart0`; `blumix.py` conecta antes do boot ou usar lançador/`wait=on`.
- **Bits:** entrada lógica `0bXX` → bit0=CLOCK (GPIO18), bit1=LATCH (GPIO23); saída lógica `0bX` → bit0=DATA (GPIO19).
- **Escopo inicial:** validação funcional de entrada/saída esperadas, sem compromisso com timing real da SNES.
