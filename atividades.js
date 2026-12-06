// Lista das atividades do site "Aulas do Prof. Leo".
// Normalmente gere-se na página admin.html. Se editares à mão:
//   "estado": "visivel"  -> aparece já
//   "estado": "oculta"   -> não aparece
//   "estado": "agendada" -> aparece a partir de "disponivelEm" (data e hora em formato ISO)
//   "icone": "robo", "conversa", "codigo", "microbit", "seguranca", "blocos", "carro" ou "estrela"
//   "pagina": "pedro" -> a atividade aparece só em profleoaf.pt/pedro (e não na página principal)
//   "tipo": "formulario" + "url": "https://..." -> aparece na aba Formulários e abre o link (sem "ficheiro")
// Mantém o formato JSON (aspas duplas) entre as marcas ATIVIDADES-INICIO e ATIVIDADES-FIM.
// Para ver uma atividade que ainda não está disponível, abre o endereço dela com #preview no fim.

window.ATIVIDADES = /*ATIVIDADES-INICIO*/[
  {
    "tipo": "formulario",
    "url": "https://profleoaf.pt/autoavaliacao.html",
    "disciplina": "TIC e CEA · 5.º e 7.º ano",
    "tema": "Autoavaliação",
    "icone": "formulario",
    "titulo": "Autoavaliação do período",
    "descricao": "Avalia o teu trabalho no período e propõe o teu nível. O professor dá-te o código da turma.",
    "estado": "agendada",
    "disponivelEm": "2026-12-09T12:00:00.000Z"
  },
  {
    "ficheiro": "labirintos.html",
    "disciplina": "CEA-STEAM · 5.º ano",
    "tema": "Scratch",
    "icone": "robo",
    "titulo": "Labirintos para o Scratch",
    "descricao": "Descarrega um labirinto e põe-no no palco do Scratch para programar o robô até à meta.",
    "estado": "visivel",
    "disponivelEm": null
  },
  {
    "ficheiro": "missao-seguranca.html",
    "disciplina": "TIC · 7.º ano",
    "tema": "Segurança",
    "icone": "seguranca",
    "titulo": "Segurança digital",
    "descricao": "Identifica os sinais de alerta em mensagens falsas e verifica a proteção do teu computador.",
    "estado": "visivel",
    "disponivelEm": null
  },
  {
    "ficheiro": "conviver-na-internet.html",
    "disciplina": "CEA-STEAM · 5.º ano",
    "tema": "Cidadania digital",
    "icone": "conversa",
    "titulo": "Conviver na Internet",
    "descricao": "Uma semana no grupo da turma: decide o que fazer em cada situação e vê como as tuas escolhas mudam o ambiente do grupo.",
    "estado": "oculta",
    "disponivelEm": null
  },
  {
    "ficheiro": "robo-programador.html",
    "disciplina": "CEA-STEAM · 5.º ano",
    "tema": "Algoritmia",
    "icone": "robo",
    "titulo": "Robô Programador",
    "descricao": "Escreve a sequência de instruções e leva o robô até ao tesouro. Seis níveis, cada um mais difícil.",
    "estado": "oculta",
    "disponivelEm": null
  },
  {
    "ficheiro": "conviver-na-internet-quiz.html",
    "disciplina": "CEA-STEAM · 5.º ano",
    "tema": "Cidadania digital",
    "icone": "seguranca",
    "titulo": "Conviver na Internet (quiz)",
    "descricao": "Versão em quiz: 10 situações sobre netiqueta, ciberbullying e dados pessoais, com uma pergunta de cada vez.",
    "estado": "oculta",
    "disponivelEm": null
  },
  {
    "ficheiro": "pedro/torres-de-cores.html",
    "pagina": "pedro",
    "disciplina": "CEA-STEAM",
    "tema": "Cores e padrões",
    "icone": "blocos",
    "titulo": "Torres de cores",
    "descricao": "Copiar torres de blocos, descobrir padrões e fazer torres de memória.",
    "estado": "oculta",
    "disponivelEm": null
  },
  {
    "ficheiro": "pedro/carro-garagem.html",
    "pagina": "pedro",
    "disciplina": "CEA-STEAM",
    "tema": "Caminhos e setas",
    "icone": "carro",
    "titulo": "Leva o carro à garagem",
    "descricao": "Pinta o teu carro na oficina, programa o caminho até à garagem (com bomba de gasolina e cones) e descobre qual dos programas leva o carro ao destino.",
    "estado": "oculta",
    "disponivelEm": null
  },
  {
    "ficheiro": "pedro/carro-inteligente.html",
    "pagina": "pedro",
    "disciplina": "CEA-STEAM",
    "tema": "Sensor, decisão e ação",
    "icone": "carro",
    "titulo": "O carro inteligente",
    "descricao": "Escreve as regras do carro, encontra as regras erradas e programa o semáforo para os carros e os peões.",
    "estado": "oculta",
    "disponivelEm": null
  }
]/*ATIVIDADES-FIM*/;

// Diz se uma atividade está disponível agora (não é preciso mexer aqui)
window.atividadeDisponivel = function (a, agora) {
  agora = agora || new Date();
  if (a.estado === 'visivel') return true;
  if (a.estado === 'agendada' && a.disponivelEm) return agora >= new Date(a.disponivelEm);
  if (a.estado === undefined && typeof a.visivel === 'boolean') return a.visivel;
  return false;
};

// Proteção das páginas que ainda não estão disponíveis (não é preciso mexer aqui)
(function () {
  var nome = decodeURIComponent(location.pathname.split('/').pop() || 'index.html').replace(/\.html$/i, '');
  var base = function (f) { return f.split('/').pop().replace(/\.html$/i, ''); };
  if (nome === 'index' || nome === 'admin' || nome === '') return;
  var a = window.ATIVIDADES.find(function (x) { return x.ficheiro && base(x.ficheiro) === nome; });
  if (a && !window.atividadeDisponivel(a) && location.hash !== '#preview') location.replace(a.pagina ? '/' + a.pagina + '/' : '/');
})();
