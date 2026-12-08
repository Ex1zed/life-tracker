import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:life_tracker/features/insights/weekly_analysis_card.dart';

void main() {
  test(
    'insights distinguish input errors from model and connection errors',
    () {
      final request = RequestOptions(path: '/insights/weekly');
      DioException httpError(int status) => DioException(
        requestOptions: request,
        response: Response<void>(requestOptions: request, statusCode: status),
        type: DioExceptionType.badResponse,
      );
      expect(weeklyAnalysisError(httpError(422)), contains('формат записей'));
      expect(weeklyAnalysisError(httpError(503)), contains('Ollama'));
      expect(weeklyAnalysisError(httpError(504)), contains('не успела'));
      expect(
        weeklyAnalysisError(
          DioException(
            requestOptions: request,
            type: DioExceptionType.connectionError,
          ),
        ),
        contains('Нет связи с сервером Life Tracker'),
      );
    },
  );

  test('only private API locations are accepted', () {
    expect(isLocalInsightsApi('http://127.0.0.1:8000/api/v1'), isTrue);
    expect(isLocalInsightsApi('http://10.0.2.2:8000/api/v1'), isTrue);
    expect(isLocalInsightsApi('https://192.168.1.10/api/v1'), isTrue);
    expect(isLocalInsightsApi('http://192.168.1.10/api/v1'), isFalse);
    expect(isLocalInsightsApi('https://127.0.0.1.example.org/api/v1'), isFalse);
    expect(isLocalInsightsApi('https://localhost@example.org/api/v1'), isFalse);
  });
}
