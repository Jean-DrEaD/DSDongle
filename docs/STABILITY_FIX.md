[English](STABILITY_FIX_EN.md) | **Português**

# Correção de estabilidade: congelamento / travamento com áudio USB no BL616 (E907)

## Sintomas

- De alguns segundos a ~3 minutos depois que o jogo abre o áudio USB do dongle (alto-falante / hápticos), o controle **congela** (o jogo continua; o personagem fica andando na última direção) ou o dongle **trava**.
- No UART aparece `exception_entry` com `mcause=0x380f000b`, às vezes depois de `irq :7 unregistered`.
- Contorno antes da correção: desativar o dispositivo de áudio (MEDIA) do dongle no Windows.

## Causa

O BL616 usa o núcleo T-Head E907 com o controlador de interrupções CLIC. Nesse núcleo o registrador `mcause` guarda, além do motivo da interrupção, o **nível de interrupção anterior (MPIL)**, e a instrução `mret` restaura o nível a partir dele.

1. **Máscara errada no tratador de traps.** O port do FreeRTOS no SDK usava a máscara `0x807FFFFF`, que mantém o MPIL. Com MPIL diferente de zero, a troca de tarefa (`ecall`) e o tick do sistema deixavam de ser reconhecidos. A própria Bouffalo trocou essa máscara para `0x800003FF` no SDK 2.3.38.
2. **Nível de interrupção vazando para as tarefas.** Com `CONFIG_HIGH_ISR_STACK`, o caminho de IRQ de baixo nível guarda `mintstatus`/`mcause` numa variável global, religa as interrupções e restaura no final. Uma interrupção aninhada sobrescreve essa variável, e uma **tarefa volta a rodar no nível de interrupção 0x0f**. Nesse nível, as interrupções de USB e Bluetooth ficam bloqueadas, então os comandos do controle param de chegar: é o congelamento.
3. **Funções de tarefa chamadas dentro de interrupção.** `taskEXIT_CRITICAL()` religava as interrupções mesmo dentro de uma ISR, e `portYIELD()` fazia `ecall` dentro de ISR, o que permite o aninhamento do item 2.

O áudio USB deixa isso muito mais provável porque gera ~1000 interrupções por segundo, somadas ao tráfego Bluetooth.

## O que o patch muda (`sdk-patches/bl616-e907-interrupt-fix.patch`)

| Marca no código | Arquivo | Mudança |
|-----------------|---------|---------|
| `MASK_OFFICIAL` | `portASM.S` | Máscara `0x800003FF`, igual à do SDK oficial 2.3.38+ |
| `NEST_FIX` | `portmacro.h` | Dentro de ISR, não religa interrupções e não faz `ecall` |
| `MPIL_EXIT` | `portContext.h` | Ao voltar para uma tarefa, zera o MPIL antes do `mret`. **Foi esta mudança que acabou com os congelamentos** |
| `EXC_RA_DIAG` | `interrupt.c` do BL616 | Diagnóstico: em exceção, imprime a tarefa e quem chamou (linha `[EXC]`) |

O arquivo de patch é a descrição oficial; a tabela é só um resumo.

## Diagnósticos que ficaram no firmware

| Saída | Significado |
|-------|-------------|
| `[MON] free: ...` | A cada 2 s, pilha livre de cada tarefa. Valores estáveis = sem vazamento |
| `[BLKISR] ...` | Chamada bloqueante dentro de interrupção. O firmware para; use `addr2line` no endereço `ra=` |
| `[BLKTASK] ...` | Tarefa rodando em nível de interrupção (não deve acontecer com o patch) |
| `[EXC] ...` | Exceção da CPU, com o endereço de quem chamou |

`printf` dentro de interrupções é suprimido (`debug_log.h`, `usb_config.h`), porque a trava de log do SDK não é segura em ISR.

## Situação dos testes (2026-12-10)

- Horas de jogo com hápticos, sem congelar nem travar; pilhas no `[MON]` estáveis.
- Ainda não testado: **alto-falante** e **microfone** do controle.
- Uma exceção de leitura desalinhada no `memcpy` apareceu uma vez durante a investigação e não se repetiu.
