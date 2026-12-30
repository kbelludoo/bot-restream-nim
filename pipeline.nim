import std/[osproc, streams, strutils, asyncdispatch, times]
import config, telemetry
import mini_ia

const FrameWidth = 1280
const FrameHeight = 720
const FrameSize = FrameWidth * FrameHeight * 4
const EstavelMinSeg* = 60.0  ## pipeline estavel a partir daqui = ciclo bom

proc cicloPipelineFuncionou*(duracaoSeg: float): bool =
  ## Sinal real do loop: FFmpeg que ficou estavel >= 60s apos a espera
  ## ajustada = bom; terminou antes (queda) ou nem iniciou = ruim.
  duracaoSeg >= EstavelMinSeg

proc medidasPipeline*(quedasRecentes, errosFfmpeg, minutosEstavel,
                      destinosAtivos: float): MedidasRestream =
  MedidasRestream(quedasRecentes: quedasRecentes, errosFfmpeg: errosFfmpeg,
                  minutosEstavel: minutosEstavel,
                  destinosAtivos: destinosAtivos)

proc runPipeline*(state: TelemetryState) {.async.} =
  let cfg = state.config

  var teeTargets: seq[string] = @[]
  for t in cfg.targets:
    if t.enabled:
      teeTargets.add("[f=flv:onfail=ignore:flvflags=no_duration_filesize]" & t.url & "/" & t.key)

  if teeTargets.len == 0:
    echo "⚠️ Nenhum destino RTMP ativo habilitado em config."
    return

  let teeDest = teeTargets.join("|")
  let intervalMs = if cfg.fps > 0: 1000 div cfg.fps else: 100

  # Frame de fundo escuro RGBA (12, 12, 12, 255)
  var frameBuffer = newString(FrameSize)
  for i in 0 ..< FrameSize div 4:
    let idx = i * 4
    frameBuffer[idx] = chr(12)
    frameBuffer[idx + 1] = chr(12)
    frameBuffer[idx + 2] = chr(12)
    frameBuffer[idx + 3] = chr(255)

  # Mini IA persistente do loop (molde do bot-template): medidas reais
  # antes da espera, registrarResultado com o mesmo vetor quando o
  # pipeline seguinte mostra se a espera funcionou. Sem dados: 2s/5s.
  var ia = novaMiniIaRestream()
  var quedasRecentes = 0.0
  var errosFfmpeg = 0.0
  var minutosEstavel = 0.0
  var pendente = false
  var medidasPendentes = MedidasRestream()

  while true:
    echo "[Stream] Disparando pipeline nativo FFmpeg para os destinos RTMP..."
    var process: Process
    let inicioCiclo = epochTime()
    try:
      let args = [
        "-hide_banner",
        "-loglevel", "warning",
        "-filter_threads", "1",
        "-thread_queue_size", "2",
        "-f", "rawvideo",
        "-pix_fmt", "rgba",
        "-video_size", "1280x720",
        "-framerate", $cfg.fps,
        "-i", "pipe:0",
        "-thread_queue_size", "32",
        "-probesize", "32k",
        "-analyzeduration", "0",
        "-reconnect", "1",
        "-reconnect_at_eof", "1",
        "-reconnect_streamed", "1",
        "-reconnect_delay_max", "5",
        "-i", cfg.radioUrl,
        "-c:v", "libx264",
        "-preset", "ultrafast",
        "-tune", "zerolatency",
        "-threads", "1",
        "-b:v", "1200k",
        "-maxrate", "1200k",
        "-bufsize", "2400k",
        "-pix_fmt", "yuv420p",
        "-g", "20",
        "-keyint_min", "10",
        "-sc_threshold", "0",
        "-c:a", "aac",
        "-b:a", "128k",
        "-ar", "44100",
        "-af", "aresample=async=1000,volume=0.8",
        "-flags", "+global_header",
        "-f", "tee",
        "-map", "0:v",
        "-map", "1:a",
        teeDest
      ]

      process = startProcess(
        "ffmpeg",
        args = args,
        options = {poUsePath, poStdErrToStdOut}
      )

      while process.running:
        try:
          process.inputStream.write(frameBuffer)
          process.inputStream.flush()
          state.framesEmitted.inc()
        except CatchableError:
          break

        await sleepAsync(intervalMs)

      process.close()
    except CatchableError as e:
      # Nem iniciou: ciclo ruim para a espera anterior, se havia.
      if pendente:
        ia.registrarResultado(medidasPendentes, funcionou = false)
        pendente = false
      errosFfmpeg = errosFfmpeg * 0.8 + 1.0
      quedasRecentes *= 0.8
      minutosEstavel = 0.0
      let mErro = medidasPipeline(quedasRecentes, errosFfmpeg,
                                  minutosEstavel, teeTargets.len.float)
      # Base 5000 preserva a espera antiga deste caminho sem dados.
      let esperaErro = ia.esperaReinicioPipelineMs(mErro, base = 5000)
      echo "[Stream] Erro ao iniciar ffmpeg: ", e.msg,
           ". Tentando em ", esperaErro, "ms..."
      if process != nil:
        try: process.close() except CatchableError: discard
      medidasPendentes = mErro
      pendente = true
      await sleepAsync(esperaErro)
      continue

    # Resultado real do ciclo que rodou apos a espera anterior.
    let duracaoSeg = epochTime() - inicioCiclo
    if pendente:
      ia.registrarResultado(medidasPendentes,
                            cicloPipelineFuncionou(duracaoSeg))
      pendente = false
    quedasRecentes *= 0.8
    if not cicloPipelineFuncionou(duracaoSeg): quedasRecentes += 1.0
    errosFfmpeg *= 0.8
    minutosEstavel = duracaoSeg / 60.0
    let m = medidasPipeline(quedasRecentes, errosFfmpeg, minutosEstavel,
                            teeTargets.len.float)
    let espera = ia.esperaReinicioPipelineMs(m)
    echo "[Stream] FFmpeg finalizado apos ", int(duracaoSeg),
         "s. Reiniciando em ", espera, "ms..."
    medidasPendentes = m
    pendente = true
    await sleepAsync(espera)
