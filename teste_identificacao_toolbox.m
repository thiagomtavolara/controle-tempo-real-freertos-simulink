% Teste de identificacao com a System Identification Toolbox.
% Estimacao: ensaio multinivel.
% Verificacao independente: ensaio prolongado de 0,5 V.

pasta = fileparts(mfilename('fullpath'));
arquivo = fullfile(pasta, 'dados', 'identificacoes', ...
    'resultado_identificao_planta', 'resultado_atraso.mat');

S = load(arquivo, 'resultado');
r = S.resultado;

% Usa somente os registros experimentais armazenados no MAT.
iEst = find(strcmp(r.arquivos, 'identificacao_multinivel_02.csv'), 1);
iVal = find(strcmp(r.arquivos, 'identificacao_01_degrau_0p5V_cooler0.csv'), 1);

assert(~isempty(iEst) && ~isempty(iVal), ...
    'Os dois ensaios esperados nao foram encontrados no MAT.');

ensaios = {r.dados{iEst}, r.dados{iVal}};
dados = cell(1, 2);

% A toolbox recebe dados em uma grade de tempo uniforme.
Ts = median(diff(ensaios{1}.t));

for j = 1:2
    d = ensaios{j};
    t = (d.t(1):Ts:d.t(end))';

    % Temperatura em relacao ao valor inicial do proprio ensaio.
    y = interp1(d.t(:), d.y(:), t, 'linear') - d.T0;

    % Reconstroi o comando aplicado a partir das mudancas registradas.
    % Entre dois eventos, o comando permanece constante.
    u = zeros(size(t));
    for k = 1:numel(d.eventos)
        idx = (t >= d.eventos(k));
        u(idx) = u(idx) + d.du(k);
    end

    dados{j} = iddata(y, u, Ts);
    dados{j}.TimeUnit = 'seconds';
    dados{j}.InterSample = 'zoh';
end

% Apenas o multinivel participa da estimacao.
modelo = tfest(dados{1}, 3, 2);
disp(modelo)

% Simula a resposta ao comando do ensaio de 0,5 V.
% A temperatura medida desse ensaio e usada apenas na comparacao.
d = ensaios{2};
uVal = dados{2}.InputData;
entradaVal = iddata([], uVal, Ts);
entradaVal.TimeUnit = 'seconds';
entradaVal.InterSample = 'zoh';

resposta = sim(modelo, entradaVal);
tVal = (0:numel(uVal)-1)' * Ts;
Tmed = dados{2}.OutputData + d.T0;
Tsim = resposta.OutputData + d.T0;

% Avalia do primeiro acionamento ate o fim do resfriamento.
inicio = find(uVal > 0, 1);
trecho = inicio:numel(uVal);
erro = Tmed(trecho) - Tsim(trecho);

fprintf('Periodo usado: %.3f s\n', Ts);
fprintf('RMSE no ensaio independente: %.3f graus C\n', ...
    sqrt(mean(erro.^2)));

figure;
subplot(2,1,1);
plot(tVal/60, Tmed, 'k', tVal/60, Tsim, 'r--');
grid on;
ylabel('Temperatura (°C)');
legend('Medida', 'Modelo estimado no multinivel', 'Location', 'best');
title('Verificacao no ensaio prolongado de 0,5 V');

subplot(2,1,2);
stairs(tVal/60, uVal);
grid on;
xlabel('Tempo (min)');
ylabel('Comando (V)');