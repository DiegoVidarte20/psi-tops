import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:psi_tops/core/config/api_config.dart';
import 'package:psi_tops/data/api/api_exception.dart';
import 'package:psi_tops/data/api/plc_api.dart';
import 'package:psi_tops/data/api/plc_socket.dart';
import 'package:psi_tops/data/models/plc.dart';
import 'package:psi_tops/data/models/plc_api_models.dart';
import 'package:psi_tops/presentation/views/connection/logic/tag_groups.dart';
import 'package:psi_tops/presentation/views/connection/widgets/live_tags_table.dart';

import 'support/fake_plc_api.dart';

void main() {
  group('Lectura de JSON', () {
    test('estado del PLC', () {
      expect(parsePlcStatus('conectado'), PlcStatus.connected);
      expect(parsePlcStatus('desconectado'), PlcStatus.disconnected);
      expect(parsePlcStatus('reconectando'), PlcStatus.connecting);
      expect(parsePlcStatus('error'), PlcStatus.error);
      expect(parsePlcStatus(true), PlcStatus.connected);
    });

    test('GET /plcs como lista y como mapa', () {
      final list = PlcInfo.listFrom({
        'plcs': [
          {
            'plc_id': 'Linea1',
            'endpoint': 's7://192.168.0.20:102/0/1',
            'estado': 'conectado',
          },
        ],
        'ids': ['Linea1'],
      });
      expect(list.single.id, 'Linea1');
      expect(list.single.transport, PlcTransport.s7comm);
      expect(list.single.host, '192.168.0.20');
      expect(list.single.status, PlcStatus.connected);

      final map = PlcInfo.listFrom({
        '192.168.0.10': {'estado': 'conectado', 'modelo': 'CPU 1516-3 PN/DP'},
      });
      expect(map.single.id, '192.168.0.10');
      expect(map.single.model, 'CPU 1516-3 PN/DP');
    });

    test('tag: grupo por DB y nombre corto', () {
      final t = LiveTag.fromJson({
        'value': 53.09,
        'type': 'Float',
      }, key: '192.168.0.10|DB_Datos.temperatura');
      expect(t.plcId, '192.168.0.10');
      expect(t.group, 'DB_Datos');
      expect(t.shortName, 'temperatura');
      expect(t.value, 53.09);

      final s7 = LiveTag.fromJson({'plc': 'Linea1', 'tag': 'marcha'});
      expect(s7.group, 'Variables');
    });

    test('PLC real de /plcs: estado_conexion manda sobre conectado', () {
      final p = PlcInfo.fromJson(demoServer().plcs.first);
      expect(p.id, '192.168.0.1');
      expect(p.port, 4840);
      expect(p.name, isNull); // "" -> se muestra la IP
      expect(p.displayName, '192.168.0.1');
      expect(p.model, 'CPU 1516-3 PN/DP');
      expect(p.family, 'S7-1500');
      expect(p.error, isNull); // ultimo_error ""
      expect(p.tagCount, 4);
      expect(p.readMode, 'subscription');
      expect(p.messages, 94894);
      expect(p.connectedSince, isNotNull);

      final reconnecting = PlcInfo.fromJson({
        'plc_id': 'x',
        'conectado': false,
        'estado_conexion': 'reconectando',
      });
      expect(reconnecting.status, PlcStatus.connecting);
    });

    test('GET /plcs con plc_id vacío: el id es el de los tags (plc / IP)', () {
      final plcs = PlcInfo.listFrom({
        'plcs': [
          {
            'plc_id': '',
            'plc': '192.168.0.1',
            'host': '192.168.0.1',
            'nombre': 'SIMATIC.S7-1500.OPC-UAServer:PLC_1',
            'estado_conexion': 'conectado',
            'num_tags': 506,
          },
          {
            'plc_id': '',
            'host': '192.168.0.3',
            'nombre': 'SIMATIC.S7-1500.OPC-UA.Application:PLC_2',
          },
        ],
      });
      expect(plcs.map((p) => p.id), ['192.168.0.1', '192.168.0.3']);
      expect(plcs.first.shortName, 'SIMATIC.S7-1500');
      expect(plcs.first.displayName, 'SIMATIC.S7-1500 · 192.168.0.1');
      expect(plcs.last.shortName, 'SIMATIC.S7-1500'); // OPC-UA.Application:PLC_2
      expect(plcs.last.ip, '192.168.0.3');
      final tag = LiveTag.fromJson({
        'plc': '192.168.0.1',
        'tag': 'DB_OPCUA_Test.Data.InitDone',
        'value': true,
      });
      expect(tag.plcId, plcs.first.id);
    });

    test('familia Siemens por el modelo', () {
      expect(siemensFamily('CPU 1516-3 PN/DP'), 'S7-1500');
      expect(siemensFamily('CPU 1511T-1 PN'), 'S7-1500');
      expect(siemensFamily('CPU 1214C DC/DC/Rly'), 'S7-1200');
      expect(siemensFamily('CPU 315-2 PN/DP'), 'S7-300');
      expect(siemensFamily('CPU 414-3'), 'S7-400');
      expect(siemensFamily(null), isNull);
    });

    test('ruta del tag con estructuras y arrays', () {
      final t = LiveTag.fromJson({
        'plc': '192.168.0.1',
        'tag': 'DB_OPCUA_Test.Data.Real32.0.Value',
        'name': 'Value',
        'db': 'DB_OPCUA_Test',
      });
      expect(t.group, 'DB_OPCUA_Test');
      expect(t.path, ['Data', 'Real32[0]', 'Value']);
      expect(t.section, 'Data.Real32[0]');
      expect(t.leafName, 'Value');
      final out = LiveTag.fromJson({
        'plc': '192.168.0.1',
        'tag': 'DB_OPCUA_Test.Data.DigitalOutput.3',
      });
      expect(out.leafName, 'DigitalOutput[3]');
      expect(out.section, 'Data');
      final root = LiveTag.fromJson({
        'plc': '192.168.0.1',
        'tag': 'DB_OPCUA_Test.var_plc2',
      });
      expect(root.section, '');
    });

    test('agrupa sueltas, estructuras y arrays en orden natural', () {
      LiveTag t(String tag) => LiveTag(plcId: 'p', name: tag);
      final blocks = groupTags([
        t('DB_OPCUA_Test.Data.Real32.10.Value'),
        t('DB_OPCUA_Test.Data.Real32.2.Enabled'),
        t('DB_OPCUA_Test.Data.Real32.2.Value'),
        t('DB_OPCUA_Test.Data.DigitalOutput.10'),
        t('DB_OPCUA_Test.Data.DigitalOutput.2'),
        t('DB_OPCUA_Test.var_plc1'),
      ]);
      final b = blocks.single;
      expect(b.name, 'DB_OPCUA_Test');
      expect(b.count, 6);
      expect(b.sections.map((s) => s.name), ['', 'Data']);
      expect(b.sections[1].tags.map((x) => x.leafName), [
        'DigitalOutput[2]',
        'DigitalOutput[10]',
      ]);
      final a = b.arrays.single;
      expect(a.name, 'Data.Real32');
      expect(a.elements.keys, [2, 10]);
      expect(a.fields, ['Value', 'Enabled']);
      expect(a.count, 3);
      expect(naturalCompare('Real32[2]', 'Real32[10]'), lessThan(0));
    });

    test('formato de valores por tipo', () {
      expect(formatTagValue(500, type: 'TIME'), '500 ms');
      expect(formatTagValue(22.5, type: 'Float'), '22,5');
      // Miles con espacio que no se corta (\u00A0), como en toda la app.
      expect(formatTagValue(17004456, type: 'UInt32'), '17\u00A0004\u00A0456');
      expect(formatTagValue(true, type: 'Boolean'), 'ON');
      expect(formatTagValue('Alarma REAL32', type: 'STRING'), 'Alarma REAL32');
      expect(formatTagValue(null), '—');
    });

    test('mensajes del WebSocket (formato de la doc)', () {
      final snap = parseSocketMessage({
        'type': 'snapshot',
        'plcs': {
          '192.168.0.10': {'estado': 'conectado', 'modelo': 'CPU 1516-3 PN/DP'},
        },
        'tags': {
          '192.168.0.10|DB_Datos.temperatura': {
            'plc': '192.168.0.10',
            'tag': 'DB_Datos.temperatura',
            'value': 53.09,
            'type': 'Float',
            'delta_ms': 512,
          },
        },
      });
      expect(snap, isA<SocketSnapshot>());
      final s = snap as SocketSnapshot;
      expect(s.plcs.single.status, PlcStatus.connected);
      expect(s.tags.single.deltaMs, 512);

      final value = parseSocketMessage({
        'timestamp': '2026-10-20T15:00:00Z',
        'plc': '192.168.0.10',
        'tag': 'DB_Datos.temperatura',
        'value': 49.36,
        'type': 'Float',
      });
      expect((value as SocketValue).tag.value, 49.36);

      final status = parseSocketMessage({
        'type': 'status',
        'plc': '192.168.0.10',
        'status': 'reconectando',
      });
      expect((status as SocketStatus).status, PlcStatus.connecting);

      expect(
        parseSocketMessage({'type': 'plc_removed', 'plc_removed': 'Linea1'}),
        isA<SocketPlcRemoved>(),
      );
      final presence = parseSocketMessage({
        'type': 'presence',
        'usuarios': ['hugo'],
        'num_clientes': 3,
      });
      expect((presence as SocketPresence).clients, 3);
    });

    test('importar: línea s7_tags con el nº de DB elegido', () {
      const real = ImportTag(
        name: 'Temperatura',
        offset: 0,
        type: 'REAL',
        line: 'Temperatura;DB?;0;REAL',
      );
      expect(real.lineFor(1), 'Temperatura;DB1;0;REAL');
      const motor = ImportTag(name: 'Motor_1', offset: 30, bit: 2, type: 'BOOL');
      expect(motor.lineFor(5), 'Motor_1;DB5;30.2;BOOL');
      const text = ImportTag(name: 'Txt', offset: 6, type: 'STRING', length: 20);
      expect(text.lineFor(1), 'Txt;DB1;6;STRING[20]');
    });

    test('cuerpo de POST /plcs según el transporte', () {
      const opc = PlcRequest(host: ' 192.168.0.10 ', transport: PlcTransport.opcua);
      expect(opc.toCreateJson(), {
        'host': '192.168.0.10',
        'transporte': 'opcua',
        'puerto': 4840,
      });
      const s7 = PlcRequest(
        host: '192.168.0.20',
        transport: PlcTransport.s7comm,
        name: 'Linea1',
        rack: 0,
        slot: 1,
        s7Tags: 'temperatura;DB1;0;REAL',
      );
      expect(s7.toCreateJson(), {
        'host': '192.168.0.20',
        'transporte': 's7comm',
        'nombre': 'Linea1',
        'rack': 0,
        'slot': 1,
        's7_tags': 'temperatura;DB1;0;REAL',
      });
      // Gateway PROFIBUS DP ↔ EtherNet/IP: lista del bloque y opciones.
      const enip = PlcRequest(
        host: '172.16.50.30',
        transport: PlcTransport.ethernetip,
        enipTags: 'estado;IN;0;UINT\nvel;IN;2;UINT;0.1',
        enip: {'modo': 'explicito', 'entrada': 100, 'salida': 150},
      );
      expect(enip.toCreateJson(), {
        'host': '172.16.50.30',
        'transporte': 'ethernetip',
        'enip_tags': 'estado;IN;0;UINT\nvel;IN;2;UINT;0.1',
        'enip': {'modo': 'explicito', 'entrada': 100, 'salida': 150},
      });
    });

    test('PLC por EtherNet/IP: transporte, lista y opciones de GET /plcs', () {
      final p = PlcInfo.fromJson({
        'plc_id': '172.16.50.30',
        'host': '172.16.50.30',
        'transporte': 'ethernetip',
        'endpoint': 'enip://172.16.50.30:44818',
        'enip_tags': 'estado;IN;0;UINT',
        'enip': {'modo': 'implicito', 'tam_entrada': 8},
      });
      expect(p.transport, PlcTransport.ethernetip);
      expect(p.transport!.label, 'EtherNet/IP');
      expect(p.port, 44818);
      expect(p.enipTags, 'estado;IN;0;UINT');
      expect(p.enip['modo'], 'implicito');
      // Un snapshot del WebSocket (sin esos campos) no los borra.
      final merged = p.merge(const PlcInfo(id: '172.16.50.30'));
      expect(merged.enipTags, 'estado;IN;0;UINT');
      expect(merged.enip['tam_entrada'], 8);
      // Sin `transporte`, sale del esquema del endpoint.
      expect(
        PlcInfo.fromJson({'plc_id': 'x', 'endpoint': 'enip://1.2.3.4:44818'})
            .transport,
        PlcTransport.ethernetip,
      );
    });

    test('mensajes de error de FastAPI', () {
      expect(ApiException.messageFrom({'detail': 'No existe'}), 'No existe');
      expect(
        ApiException.messageFrom({
          'detail': [
            {
              'loc': ['body', 'host'],
              'msg': 'Field required',
            },
          ],
        }),
        'host: Field required',
      );
      expect(
        ApiException.messageFrom({'ok': false, 'mensaje': 'Ya existe'}),
        'Ya existe',
      );
    });

    test('URL del WebSocket', () {
      expect(
        ApiConfig.wsUri('http://161.132.235.184:8000').toString(),
        'ws://161.132.235.184:8000/ws',
      );
      expect(
        ApiConfig.wsUri('https://api.psi.pe/', apiKey: 'k').toString(),
        'wss://api.psi.pe/ws?api_key=k',
      );
    });
  });

  group('PlcApi', () {
    test('POST /plcs con ok:false lanza el mensaje de la API', () async {
      final server = demoServer();
      final api = PlcApi(baseUrl: 'http://api.test', client: server.client);
      await expectLater(
        api.addPlc(
          const PlcRequest(host: '192.168.0.1', transport: PlcTransport.opcua),
        ),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            contains('ya está gestionado'),
          ),
        ),
      );
    });

    test('ids con espacios van codificados en la URL', () async {
      Uri? called;
      final api = PlcApi(
        baseUrl: 'http://api.test/',
        client: MockClient((req) async {
          called = req.url;
          return http.Response('{"ok":true}', 200);
        }),
      );
      await api.reconnect('Linea 1');
      expect(called.toString(), 'http://api.test/plcs/Linea%201/reconectar');
    });

    test('sin red -> ApiException de red', () async {
      final server = FakePlcServer()..down = true;
      final api = PlcApi(baseUrl: 'http://api.test', client: server.client);
      await expectLater(
        api.listPlcs(),
        throwsA(isA<ApiException>().having((e) => e.isNetwork, 'red', true)),
      );
    });

    test('422 -> mensaje del detail', () async {
      final api = PlcApi(
        baseUrl: 'http://api.test',
        client: MockClient(
          (_) async => http.Response(
            '{"detail":[{"loc":["body","host"],"msg":"Field required"}]}',
            422,
          ),
        ),
      );
      await expectLater(
        api.identify('x'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'status', 422)
              .having((e) => e.message, 'message', 'host: Field required'),
        ),
      );
    });
  });

  group('PlcController', () {
    test('carga PLC y tags, y aplica los valores del WebSocket', () async {
      final t = testPlc(demoServer());
      t.ctrl.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(t.ctrl.total, 2);
      expect(t.ctrl.connectedCount, 1);
      expect(t.ctrl.plc('192.168.0.3')!.status, PlcStatus.disconnected);
      expect(t.ctrl.tagsOf('192.168.0.1'), hasLength(4));

      var notified = 0;
      t.ctrl.addListener(() => notified++);
      for (var i = 0; i < 20; i++) {
        t.socket.emit(
          SocketValue(
            LiveTag(
              plcId: '192.168.0.1',
              name: 'DB_OPCUA_Test.Data.Real32.0.Value',
              value: 20.0 + i,
            ),
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));
      // 20 valores -> un solo redibujado
      expect(notified, 1);
      final v = t.ctrl
          .tagsOf('192.168.0.1')
          .firstWhere((x) => x.section == 'Data.Real32[0]' && x.leafName == 'Value');
      expect(v.value, 39.0);
      expect(v.group, 'DB_OPCUA_Test'); // conserva el `db` de /tags

      t.socket.emit(const SocketPlcRemoved('192.168.0.3'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(t.ctrl.total, 1);
      t.ctrl.dispose();
    });

    test('error de API queda en apiError', () async {
      final t = testPlc(FakePlcServer()..down = true);
      t.ctrl.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(t.ctrl.loaded, isTrue);
      expect(t.ctrl.apiError, contains('No se pudo conectar'));
      t.ctrl.dispose();
    });
  });
}
