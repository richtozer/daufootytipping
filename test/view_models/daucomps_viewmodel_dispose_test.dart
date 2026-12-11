import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:test/test.dart';

void main() {
  test('a view model that never started listening disposes cleanly', () {
    final viewModel = DAUCompsViewModel(null, false, skipInit: true);

    expect(viewModel.dispose, returnsNormally);
  });
}
