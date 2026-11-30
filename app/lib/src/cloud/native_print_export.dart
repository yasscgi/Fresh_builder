import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import '../workspace/native_viewport_controller.dart';
import 'supabase_bootstrap.dart';

class NativePrintAccess {
  const NativePrintAccess({required this.userId,required this.requiresCredits,required this.cost,required this.available});
  final String userId;
  final bool requiresCredits;
  final int cost,available;
}
class NativePrintResult {
  const NativePrintResult(this.path,this.triangles,this.watertight,this.charged);
  final String path;
  final int triangles,charged;
  final bool watertight;
}

/// Uses the same authenticated, server-authoritative access and reservation
/// endpoints as the web builder. Preview permission is not export permission.
class NativePrintExport {
  final _client=FreshSupabaseBootstrap.requireClient();
  String get _userId => _client.auth.currentUser?.id ?? '';
  Map<String,String> _headers(String userId) {
    final session=_client.auth.currentSession;
    if(session==null || userId.isEmpty || _userId!=userId) throw StateError('Sign in again before exporting.');
    return {'Authorization':'Bearer ${session.accessToken}','Content-Type':'application/json'};
  }

  Map<String,dynamic> _decode(http.Response response) {
    if(response.statusCode==402) throw StateError('Not enough Credits. Buy Credits on FreshSTL.com and retry.');
    final dynamic data;
    try {data=jsonDecode(response.body);} catch (_) {throw StateError('Export server returned HTTP ${response.statusCode}. Try again.');}
    if(data is! Map<String,dynamic>) throw StateError('Invalid export server response.');
    if(response.statusCode<200 || response.statusCode>=300) {
      throw StateError(data['error']?.toString() ?? 'Export server returned HTTP ${response.statusCode}.');
    }
    return data;
  }

  Future<NativePrintAccess> checkAccess(String productId) async {
    final userId=_userId;
    final response=await http.get(Uri.https('freshstl.com','/api/credits',{'productId':productId}),headers:_headers(userId)).timeout(const Duration(seconds:45));
    final data=_decode(response);
    final product=data['product'];
    if(data['authenticated']!=true || product is! Map || product['id']!=productId) {
      throw StateError('Could not verify export permission. Sign in and try again.');
    }
    final requires=product['requiresCredits']==true;
    if(!requires && product['hasAccess']!=true) {
      throw StateError('Purchase this product on FreshSTL.com before exporting.');
    }
    final cost=(product['cost'] as num?)?.toInt()??0;
    final wallet=data['wallet'];
    final available=wallet is Map ? (wallet['available'] as num?)?.toInt()??0 : 0;
    if(requires && cost<=0) throw StateError('This product has no configured Credit price.');
    if(_userId!=userId) throw StateError('Account changed. Retry the export.');
    return NativePrintAccess(userId:userId,requiresCredits:requires,cost:cost,available:available);
  }

  Future<Map<String,dynamic>> _post(String userId,Map<String,dynamic> body) async {
    final response=await http.post(Uri.https('freshstl.com','/api/credits/export'),headers:_headers(userId),body:jsonEncode(body)).timeout(const Duration(seconds:90));
    final data=_decode(response);
    if(data['success']!=true) throw StateError('Export service did not confirm the operation.');
    return data;
  }

  Future<NativePrintResult> export({
    required String productId,required String productName,required String format,
    required NativePrintAccess access,required NativeViewportController viewport,
    required bool repaired,required void Function(String) onProgress,
  }) async {
    if(format!='stl' && format!='3mf') throw ArgumentError('Unsupported export format.');
    final current=await checkAccess(productId);
    if(current.userId!=access.userId || current.requiresCredits!=access.requiresCredits || (current.requiresCredits && current.cost!=access.cost)) {
      throw StateError('Export access or pricing changed. Please retry.');
    }
    final temp=await (await getTemporaryDirectory()).createTemp('freshbuilder-print-');
    String? reservation;
    bool completionAttempted=false;
    int charged=0;
    try {
      onProgress('Validating printable geometry…');
      final validation=await viewport.validateCurrentPrint();
      if(validation==null || validation.triangleCount<=0) throw StateError('No printable geometry is loaded.');
      if(!repaired && validation.invalidIndices>0) throw StateError('Invalid geometry. Try Repair & Export.');
      final repair=repaired?await viewport.previewSafeRepair():null;
      if(repaired && (repair==null || repair.keptTriangles<=0)) throw StateError('No printable triangles remain after repair.');
      final safeName=productName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'),'-');
      final stamp=DateTime.now().microsecondsSinceEpoch;
      final name='${safeName.isEmpty?"fresh-builder":safeName}${repaired?"-repaired":""}-$stamp.$format';
      final local=File('${temp.path}${Platform.pathSeparator}$name');
      final outputDir=Directory('${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}FreshBuilder Exports');
      await outputDir.create(recursive:true);
      final output=File('${outputDir.path}${Platform.pathSeparator}$name');
      onProgress('Baking current pose and assets to ${format.toUpperCase()}…');
      final status= format=='stl'
        ? (repaired?await viewport.exportRepairedStl(local.path):await viewport.exportCurrentStl(local.path))
        : (repaired?await viewport.exportRepaired3mf(local.path):await viewport.exportCurrent3mf(local.path));
      if(status==null || status.triangleCount<=0 || !await local.exists()) throw StateError('Native export produced no printable file.');
      final bytes=await local.readAsBytes();
      if(bytes.length<84) throw StateError('Native export produced an incomplete file.');
      if(format=='stl') {
        final count=ByteData.sublistView(bytes).getUint32(80,Endian.little);
        if(count!=status.triangleCount || bytes.length!=84+count*50) throw StateError('STL triangle count or file length is invalid.');
      } else if(bytes[0]!=0x50 || bytes[1]!=0x4b || bytes[2]!=3 || bytes[3]!=4) {
        throw StateError('3MF package is invalid.');
      }
      if(access.requiresCredits) {
        if(bytes.length>50*1024*1024) throw StateError('Credit exports are limited to 50 MB. Reduce model complexity.');
        final digest=sha256.convert(bytes).toString();
        onProgress('Reserving Credits…');
        final start=await _post(access.userId,{'action':'start','productId':productId,'designHash':digest,'format':format,'byteLength':bytes.length});
        reservation=start['reservationId']?.toString();
        if(reservation==null || reservation.isEmpty) throw StateError('No export reservation returned.');
        var link=start['downloadUrl']?.toString()??'';
        if(link.isEmpty) {
          if(start['needsUpload']!=false) {
            final bucket=start['bucket']?.toString();
            final path=start['storagePath']?.toString();
            final token=start['uploadToken']?.toString();
            if(bucket!='credit-exports' || path==null || token==null || token.isEmpty) throw StateError('Invalid signed upload response.');
            onProgress('Uploading printable file securely…');
            await _client.storage.from('credit-exports').uploadBinaryToSignedUrl(path,token,bytes).timeout(const Duration(minutes:3));
          }
          onProgress('Verifying and completing export…');
          completionAttempted=true;
          final complete=await _post(access.userId,{'action':'complete','reservationId':reservation,'format':format});
          charged=(complete['charged'] as num?)?.toInt()??0;
          link=complete['downloadUrl']?.toString()??'';
        }
        if(Uri.tryParse(link)?.scheme!='https') throw StateError('Server has not confirmed a completed export. Check your export history before retrying.');
        // Server verifies the same SHA-256 bytes and captures the reservation.
        // Publish the local file only once this has been confirmed.
        reservation=null;
      }
      if(_userId!=access.userId) throw StateError('Account changed. Check your export history before retrying.');
      onProgress('Saving printable file…');
      await local.copy(output.path);
      return NativePrintResult(output.path,status.triangleCount,repair?.watertight??validation.watertight,charged);
    } catch (_) {
      // Do not cancel an ambiguous complete request: it may have captured the
      // charge already. The same digest can be retried without a second charge.
      if(reservation!=null && !completionAttempted) {
        try {await _post(access.userId,{'action':'cancel','reservationId':reservation});} catch (_) {}
      }
      rethrow;
    } finally {
      try {await temp.delete(recursive:true);} catch (_) {}
    }
  }
}
