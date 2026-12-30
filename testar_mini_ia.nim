## Teste da mini IA do bot-restream-nim: empacotamento ternario,
## limite do ajuste e aprendizado mudando a saida.
import std/[os, strutils]
import std/unittest
import mini_ia

suite "mini IA bot-restream-nim":
  test "empacotamento ternario 5 por byte sem erro":
    var pesos: seq[int]
    for i in 0 ..< 20: pesos.add((i mod 3) - 1)
    let bytes = empacotarTernario(pesos)
    check bytes.len == 4
    check desempacotarTernario(bytes, 20) == pesos

  test "sem dados devolve a base e extremo respeita o limite":
    let ia = novaMiniIaRestream("")
    check ia.esperaReinicioPipelineMs(MedidasRestream()) == AjusteBase
    var m = MedidasRestream()
    m.quedasRecentes = 1000.0
    let ajuste = ia.esperaReinicioPipelineMs(m)
    check ajuste >= AjusteMinimo and ajuste <= AjusteMaximo

  test "aprendizado muda a saida":
    var ia = novaMiniIaRestream("")
    var m = MedidasRestream()
    m.quedasRecentes = 5.0
    let antes = ia.esperaReinicioPipelineMs(m)
    for _ in 1 .. 30:
      ia.registrarResultado(m, funcionou = false)
    let depois = ia.esperaReinicioPipelineMs(m)
    echo "  ajuste antes=", antes, " depois de aprender=", depois,
         " pesos=", ia.pesos, " empacotados=", ia.pesosEmpacotados().len, " byte(s)"
    check depois != antes

suite "log persistente mini IA bot-restream-nim":
  test "aprender grava log legivel e nova instancia retoma":
    let caminho = getTempDir() / "mini_ia_log_teste_bot-restream-nim.log"
    removeFile(caminho)
    var m = MedidasRestream()
    m.errosFfmpeg = 1000.0
    var ia = novaMiniIaRestream(caminho)
    for _ in 1 .. 30:
      ia.registrarResultado(m, funcionou = false)
    check fileExists(caminho)
    let conteudo = readFile(caminho)
    check "ts=" in conteudo
    check "entradas=" in conteudo
    check "ajuste=" in conteudo
    check "resultado=ruim" in conteudo
    check "pesos=" in conteudo
    var ia2 = novaMiniIaRestream(caminho)
    check ia2.pesos == ia.pesos
    check ia2.esperaReinicioPipelineMs(m) == ia.esperaReinicioPipelineMs(m)
    echo "  log: ", conteudo.splitLines()[^2]
    removeFile(caminho)

  test "log ausente ou corrompido nao quebra":
    let caminho = getTempDir() / "mini_ia_log_teste_bot-restream-nim.log"
    removeFile(caminho)
    check novaMiniIaRestream(caminho).pesos == novaMiniIaRestream("").pesos
    writeFile(caminho, "lixo sem pesos\npesos=zz\npesos=\n")
    check novaMiniIaRestream(caminho).pesos == novaMiniIaRestream("").pesos
    removeFile(caminho)

import pipeline

suite "aprendizado no loop bot-restream-nim":
  test "sinal do ciclo: estavel >=60s bom, queda antes ruim":
    check cicloPipelineFuncionou(3600.0)
    check cicloPipelineFuncionou(60.0)
    check not cicloPipelineFuncionou(59.9)
    check not cicloPipelineFuncionou(0.0)

  test "ciclos com queda gravam log, retomam e mudam a espera":
    let caminho = getTempDir() / "mini_ia_loop_teste_bot-restream-nim.log"
    removeFile(caminho)
    var ia = novaMiniIaRestream(caminho)
    # Sem dados: espera padrao preservada (2s normal, 5s erro de inicio).
    check ia.esperaReinicioPipelineMs(MedidasRestream()) == 2000
    check ia.esperaReinicioPipelineMs(MedidasRestream(), base = 5000) == 5000
    # Mesmo fluxo de pipeline.nim: espera com medidas reais, depois
    # registrarResultado(pendente, cicloPipelineFuncionou(duracao)).
    var quedas = 0.0
    var erros = 0.0
    var pendente = false
    var medidasPendentes = MedidasRestream()
    var esperaAntes = 0
    for i in 1 .. 30:
      let duracaoSeg = 5.0  # FFmpeg caiu rapido todo ciclo
      if pendente:
        ia.registrarResultado(medidasPendentes,
                              cicloPipelineFuncionou(duracaoSeg))
      quedas = quedas * 0.8 + 1.0
      erros *= 0.8
      let m = medidasPipeline(quedas, erros, duracaoSeg / 60.0, 3.0)
      if i == 2: esperaAntes = ia.esperaReinicioPipelineMs(m)
      medidasPendentes = m
      pendente = true
    let esperaDepois = ia.esperaReinicioPipelineMs(medidasPendentes)
    check fileExists(caminho)
    let conteudo = readFile(caminho)
    check conteudo.count("resultado=ruim") == 29  # 1o ciclo sem pendente
    echo "  loop: espera ciclo2=", esperaAntes, " apos 29 quedas=",
         esperaDepois, " quedasRecentes=", quedas, " pesos=", ia.pesos
    check esperaDepois != esperaAntes
    check esperaDepois >= AjusteMinimo and esperaDepois <= AjusteMaximo
    var ia2 = novaMiniIaRestream(caminho)
    check ia2.pesos == ia.pesos
    removeFile(caminho)
    # Log impossivel nao derruba o aprendizado.
    var iaSemLog = novaMiniIaRestream(
      getTempDir() / "pasta_que_nao_existe_xyz" / "mini_ia.log")
    iaSemLog.registrarResultado(medidasPipeline(5.0, 0.0, 0.0, 3.0), false)
    check iaSemLog.esperaReinicioPipelineMs(MedidasRestream()) == 2000
