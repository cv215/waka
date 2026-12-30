import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/live_fleet_page.dart';
import 'governance_test.dart' as g;

void main() {
  testWidgets('Aperçu de la carte locale', (tester) async {
    await tester.runAsync(() async {
      final fonts=FontLoader('Manrope');
      for(final weight in [400,500,600,700]) {
        fonts.addFont(rootBundle.load('assets/fonts/Manrope-$weight.ttf'));
      }
      await fonts.load();
      await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });
    for(final size in const [Size(1176, 780),Size(390,790)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final (server,s,_)=(await tester.runAsync(()=>g.ready(['HABILITATIONS'])))!;
      final generated = DateTime.utc(2026,12,28,8,46,22);
      final dots=[[3.8686,11.516],[3.8855,11.524],[3.837,11.523],[3.849,11.546],[3.856,11.488],[3.885,11.476],[3.865,11.559],[3.819,11.499]];
      server.on('GET /api/v1/admin/live-rides',(_)=>g.json(200,{
        'generatedAt':generated.toIso8601String(),
        'vehicles':[for (final (i,coordinates) in dots.indexed) {
          'id':'demo_vehicle_$i', 'city':'Yaoundé', 'rides':1, 'onboard':i%4, 'capacity':4, 'waiting':i%2,
          'mode':['shared','vip','voyage'][i%3],
          'position':{'latitude':coordinates.first,'longitude':coordinates.last,'at':generated.subtract(Duration(seconds:i*2)).toIso8601String()}
        }]
      }));
      final key=GlobalKey();
      await tester.pumpWidget(MaterialApp(theme:buildAdminTheme(dark:size.width>600),
        home:RepaintBoundary(key:key,child:Scaffold(body:LiveFleetPage(session:s)))));
      for(var i=0;i<5;i++){
        await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:180)));
        await tester.pump(const Duration(milliseconds:50));
      }
      final boundary=key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(()async{
        final image=await boundary.toImage();
        final bytes=await image.toByteData(format:ui.ImageByteFormat.png);
        await File('../../../adminlive/screen-${size.width.toInt()}.png').writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox.shrink());
    }
    tester.view.reset();
  });
}
