function resultado = identificar_planta()
% IDENTIFICAR_PLANTA Ajusta um modelo termico a ensaios em malha aberta.
%
% Uso:
%   resultado = identificar_planta;
%
% Modelo continuo:
%   G(s) = K1/(tau1*s + 1) + K2/(tau2*s + 1) + K3/(tau3*s + 1)
%
% Entrada: comando nominal de aquecimento da lampada, em V.
% Saida: variacao da temperatura em relacao a temperatura inicial, em C.
%
% Os CSVs devem iniciar com as colunas:
%   timestamp,modo,setpoint,temperatura,controle
%
% O tempo deve estar em ms. Antes do primeiro acionamento, devem
% existir pelo menos duas medicoes com o comando de aquecimento em zero.
%
% Requer a Optimization Toolbox para executar lsqnonlin.
% Compativel com MATLAB R2014a.
%
% Autor: Thiago Miorando Tavolara
% TCC em Engenharia de Controle e Automacao - UFRGS

pastaProjeto = fileparts(mfilename('fullpath'));
pastaEnsaios = fullfile(pastaProjeto, 'dados', 'ensaios');

if ~exist(pastaEnsaios, 'dir')
    mkdir(pastaEnsaios);
end

[arquivos, pastaSelecionada] = uigetfile( ...
    fullfile(pastaEnsaios, '*.csv'), ...
    'Selecione os ensaios em malha aberta', ...
    'MultiSelect', 'on');

if isequal(arquivos, 0)
    error('Selecao de arquivos cancelada.');
end

if ischar(arquivos)
    arquivos = {arquivos};
end

%% Leitura e preparacao dos ensaios

numeroEnsaios = numel(arquivos);
dados = cell(1, numeroEnsaios);
passos = zeros(1, numeroEnsaios);

for j = 1:numeroEnsaios
    caminho = fullfile(pastaSelecionada, arquivos{j});
    dados{j} = ler_ensaio(caminho);

    % Regra utilizada nos ensaios do TCC.
    if strcmpi(arquivos{j}, 'identificacao_multinivel_02.csv')
        passos(j) = 2;
    else
        passos(j) = 5;
    end
end

fprintf('Identificacao conjunta com %d ensaio(s).\n', numeroEnsaios);

%% Estimacao dos ganhos e das constantes de tempo

% Ordem dos parametros: K1, K2, K3, tau1, tau2, tau3.
% A busca e realizada em escala logaritmica.
ganhosIniciais = [0.7, 4.5, 19];
temposIniciais = [2.5, 29, 820];

pInicial = log([ganhosIniciais, temposIniciais]);
pMinimo = log([1e-4, 1e-4, 1e-4, 0.05, 0.05, 0.05]);
pMaximo = log([100, 100, 100, 10000, 10000, 10000]);

opcoes = optimset( ...
    'Display', 'off', ...
    'MaxIter', 160, ...
    'MaxFunEvals', 3000, ...
    'TolFun', 1e-8, ...
    'TolX', 1e-8);

[p, custo, ~, flag, saida] = lsqnonlin( ...
    @(x) calcular_residuos(x, dados, passos), ...
    pInicial, pMinimo, pMaximo, opcoes);

modelo.K = exp(p(1:3));
modelo.tau = exp(p(4:6));
modelo.p = p;
modelo.custo = custo;
modelo.exitflag = flag;
modelo.output = saida;

if flag <= 0
    warning('Confira a saida do otimizador: exitflag = %d.', flag);
end

%% Avaliacao com todas as amostras de cada registro

modelo.RMSE = zeros(1, numeroEnsaios);
modelo.MAE = zeros(1, numeroEnsaios);
modelo.previsao = cell(1, numeroEnsaios);

for j = 1:numeroEnsaios
    ensaio = dados{j};

    variacaoTemperatura = prever_variacao( ...
        modelo.K, modelo.tau, ensaio, 1);

    temperaturaPrevista = ensaio.T0 + variacaoTemperatura;
    erro = ensaio.y - temperaturaPrevista;

    modelo.previsao{j} = temperaturaPrevista;
    modelo.RMSE(j) = sqrt(mean(erro.^2));
    modelo.MAE(j) = mean(abs(erro));
end

%% Organizacao e salvamento dos resultados

pastaBase = fullfile(pastaProjeto, 'dados', 'identificacoes');

if ~exist(pastaBase, 'dir')
    mkdir(pastaBase);
end

nomePasta = ['resultado_identificacao_' datestr(now, 'yyyymmdd_HHMMSS')];
pastaSaida = fullfile(pastaBase, nomePasta);

if exist(pastaSaida, 'dir')
    pastaSaida = tempname(pastaBase);
end

mkdir(pastaSaida);

resultado.modelos = modelo;
resultado.dados = dados;
resultado.passos_ajuste = passos;
resultado.arquivos = arquivos;
resultado.pasta = pastaSaida;
resultado.descricao = [ ...
    'Tres parcelas de primeira ordem em paralelo. ', ...
    'Custo igual a soma dos erros quadraticos medios dos ensaios.'];

save(fullfile(pastaSaida, 'resultado_identificacao.mat'), ...
    'resultado', '-v7');

caminhoTexto = fullfile(pastaSaida, 'parametros.txt');
fid = fopen(caminhoTexto, 'w');

if fid < 0
    error('Nao foi possivel criar o arquivo: %s', caminhoTexto);
end

fecharTexto = onCleanup(@() fclose(fid));

fprintf(fid, 'Modelo termico de tres parcelas em paralelo\n');
fprintf(fid, 'exitflag = %d\n', modelo.exitflag);
fprintf(fid, 'custo = %.17g\n\n', modelo.custo);
fprintf(fid, 'K = [%.17g %.17g %.17g];\n', modelo.K);
fprintf(fid, 'tau = [%.17g %.17g %.17g];\n\n', modelo.tau);

fprintf(fid, ['G(s) = %.12g/(%.12g*s + 1) + ', ...
    '%.12g/(%.12g*s + 1) + %.12g/(%.12g*s + 1)\n\n'], ...
    modelo.K(1), modelo.tau(1), ...
    modelo.K(2), modelo.tau(2), ...
    modelo.K(3), modelo.tau(3));

fprintf(fid, 'Erros nos registros completos utilizados no ajuste:\n');

for j = 1:numeroEnsaios
    fprintf(fid, '%s: RMSE = %.6f C | MAE = %.6f C\n', ...
        arquivos{j}, modelo.RMSE(j), modelo.MAE(j));
end

clear fecharTexto

%% Graficos dos ensaios

for j = 1:numeroEnsaios
    ensaio = dados{j};
    temperaturaPrevista = modelo.previsao{j};

    figura = figure( ...
        'Name', ['Identificacao da planta - ' arquivos{j}], ...
        'Units', 'normalized', ...
        'Position', [0.1, 0.15, 0.8, 0.7]);

    subplot(3, 1, 1);
    plot(ensaio.t, ensaio.y, 'k', ...
         ensaio.t, temperaturaPrevista, 'r-');
    grid on;
    ylabel('Temperatura (C)');
    legend('Medida', 'Modelo', 'Location', 'best');

    subplot(3, 1, 2);
    plot(ensaio.t, ensaio.y - temperaturaPrevista, 'r-');
    grid on;
    xlabel('Tempo (s)');
    ylabel('Medida - modelo (C)');

    subplot(3, 1, 3);
    stairs(ensaio.t, ensaio.u, 'k');
    grid on;
    xlabel('Tempo (s)');
    ylabel('Comando (V)');

    nomeFigura = sprintf('ajuste_%d.png', j);
    print(figura, fullfile(pastaSaida, nomeFigura), '-dpng', '-r150');
end

fprintf('\nParametros obtidos nesta execucao:\n');
fprintf('K   = [%.17g %.17g %.17g];\n', modelo.K);
fprintf('tau = [%.17g %.17g %.17g];\n', modelo.tau);

for j = 1:numeroEnsaios
    fprintf('%s: RMSE = %.6f C | MAE = %.6f C\n', ...
        arquivos{j}, modelo.RMSE(j), modelo.MAE(j));
end

fprintf('Resultados salvos em: %s\n', pastaSaida);

end


function ensaio = ler_ensaio(caminho)
% Le o CSV e identifica os instantes de mudanca do comando.

fid = fopen(caminho, 'r');
if fid < 0
    error('Nao foi possivel abrir: %s', caminho);
end

cabecalho = fgetl(fid);
fclose(fid);

if ~ischar(cabecalho)
    error('Arquivo vazio: %s', caminho);
end

colunas = strsplit(strtrim(cabecalho), ',');
esperadas = {'timestamp', 'modo', 'setpoint', 'temperatura', 'controle'};

if numel(colunas) < 5 || ~all(strcmp(colunas(1:5), esperadas))
    error('Cabecalho inesperado em: %s', caminho);
end

a = dlmread(caminho, ',', 1, 0);

if isempty(a) || size(a, 2) < 5 || any(any(~isfinite(a(:, 1:5))))
    error('Dados invalidos em: %s', caminho);
end

ensaio.t = (a(:, 1) - a(1, 1)) / 1000;
ensaio.y = a(:, 4);
ensaio.u = a(:, 5);
ensaio.arquivo = caminho;

if any(diff(ensaio.t) <= 0)
    error('Os instantes devem ser estritamente crescentes: %s', caminho);
end

primeiroAcionamento = find(ensaio.u > 0, 1);
if isempty(primeiroAcionamento)
    error('O ensaio nao possui acionamento positivo: %s', caminho);
end

instanteInicial = ensaio.t(primeiroAcionamento);
trechoInicial = ensaio.t < instanteInicial & ...
                ensaio.t >= instanteInicial - 60;

if sum(trechoInicial) < 2 || any(ensaio.u(trechoInicial) ~= 0)
    error('Trecho inicial com comando zero insuficiente: %s', caminho);
end

if any(a(ensaio.u > 0, 2) ~= 0)
    error('O acionamento deve ocorrer em malha aberta: %s', caminho);
end

ensaio.T0 = mean(ensaio.y(trechoInicial));

indicesEventos = [1; find(diff(ensaio.u) ~= 0) + 1];
ensaio.eventos = ensaio.t(indicesEventos);
ensaio.du = diff([0; ensaio.u(indicesEventos)]);

end


function residuos = calcular_residuos(p, dados, passos)
% Pondera cada ensaio pelo numero de amostras utilizadas no ajuste.

K = exp(p(1:3));
tau = exp(p(4:6));
porEnsaio = cell(numel(dados), 1);

for j = 1:numel(dados)
    ensaio = dados{j};
    indices = 1:passos(j):numel(ensaio.t);

    prevista = prever_variacao(K, tau, ensaio, passos(j));
    medida = ensaio.y(indices) - ensaio.T0;

    porEnsaio{j} = (prevista - medida) / sqrt(numel(indices));
end

residuos = vertcat(porEnsaio{:});

end


function variacaoTemperatura = prever_variacao(K, tau, ensaio, passo)
% Soma as respostas dos tres ramos a todas as mudancas do comando.

tempo = ensaio.t(1:passo:end);

% Cada coluna corresponde a um evento. Antes do evento, sua
% contribuicao e zero. Todos os eventos sao preservados, inclusive
% quando apenas parte dos instantes de medicao e usada no ajuste.
tempoDesdeEvento = max(bsxfun(@minus, tempo, ensaio.eventos.'), 0);

variacaoTemperatura = zeros(size(tempo));

for i = 1:3
    respostaDegrau = -expm1(-tempoDesdeEvento / tau(i));
    variacaoTemperatura = variacaoTemperatura + ...
        K(i) * (respostaDegrau * ensaio.du);
end

end