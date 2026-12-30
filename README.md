# bot-restream-nim ⚡

Ultra-Low RAM Stream HUD & RTMP Fan-out Relay reescrito em **Nim 2.2** com 100% de paridade com Go e Rust.

## Recursos
- **Fan-out RTMP Paralelo:** Transmissão simultânea de baixa latência para Twitch, Kick e YouTube via FFmpeg nativo.
- **Micro-Consumo de Memória:** Execução completa em < 5MB de RAM com gerenciamento ORC (`--mm:orc`).
- **Telemetria HTTP na Porta 3011:** Endpoints `/api/status`, `/status.json` e `/api/telemetry` com paridade 100%.

## Compilação Cruzada (Linux x86_64 via Zig)
```powershell
nim c --os:linux --cpu:amd64 --gcc.exe:zigcc-linux-gnu.bat --gcc.linkerexe:zigcc-linux-gnu.bat -d:ssl -d:release -o:restream-nim-linux main.nim
```

## Mini IA especialista neste programa

Este programa tem uma mini IA dentro dele (`mini_ia.nim`), especialista somente nele: nao conversa, nao sabe do mundo e nao muda nenhuma regra do programa. Ela le medidas internas e ajusta a espera antes de reiniciar o pipeline quando o FFmpeg termina, dentro do limite 2000..30000 ms (padrao 2000 sem dados, comportamento atual preservado). Pesos ternarios -1/0/+1 (1,58 bit, empacotados 5 por byte), inferencia por soma/subtracao e aprendizado com o resultado do ajuste (`registrarResultado`). Teste: `nim c --mm:orc -d:release -r testar_mini_ia.nim`.

**Log da mini IA:** cada aprendizado anexa uma linha legível em
`mini_ia.log` (caminho parametrizável em `novaMiniIa*(caminhoLog)`):
`ts=<epoch> entradas=<csv> ajuste=<saida> resultado=bom|ruim pesos=<hex ternário>`.
Ao abrir, a mini IA relê o log e retoma os pesos da última linha
válida, sem perder o que coletou; apagar o arquivo zera o aprendizado.

**Aprendizado no loop:** em `pipeline.nim` a instancia e persistente e o sinal e real: pipeline estavel >= 60s apos a espera = `bom`, queda antes disso ou FFmpeg que nem inicia = `ruim`, com medidas reais (quedas/erros recentes com decaimento, minutos estavel, destinos ativos); sem dados a espera segue 2s (5s no erro de inicio).
