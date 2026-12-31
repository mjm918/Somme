// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'search.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$SearchEvent {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SearchEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'SearchEvent()';
}


}

/// @nodoc
class $SearchEventCopyWith<$Res>  {
$SearchEventCopyWith(SearchEvent _, $Res Function(SearchEvent) __);
}


/// Adds pattern-matching-related methods to [SearchEvent].
extension SearchEventPatterns on SearchEvent {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( SearchEvent_Hits value)?  hits,TResult Function( SearchEvent_Done value)?  done,required TResult orElse(),}){
final _that = this;
switch (_that) {
case SearchEvent_Hits() when hits != null:
return hits(_that);case SearchEvent_Done() when done != null:
return done(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( SearchEvent_Hits value)  hits,required TResult Function( SearchEvent_Done value)  done,}){
final _that = this;
switch (_that) {
case SearchEvent_Hits():
return hits(_that);case SearchEvent_Done():
return done(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( SearchEvent_Hits value)?  hits,TResult? Function( SearchEvent_Done value)?  done,}){
final _that = this;
switch (_that) {
case SearchEvent_Hits() when hits != null:
return hits(_that);case SearchEvent_Done() when done != null:
return done(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( List<SearchHit> field0)?  hits,TResult Function( String? error)?  done,required TResult orElse(),}) {final _that = this;
switch (_that) {
case SearchEvent_Hits() when hits != null:
return hits(_that.field0);case SearchEvent_Done() when done != null:
return done(_that.error);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( List<SearchHit> field0)  hits,required TResult Function( String? error)  done,}) {final _that = this;
switch (_that) {
case SearchEvent_Hits():
return hits(_that.field0);case SearchEvent_Done():
return done(_that.error);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( List<SearchHit> field0)?  hits,TResult? Function( String? error)?  done,}) {final _that = this;
switch (_that) {
case SearchEvent_Hits() when hits != null:
return hits(_that.field0);case SearchEvent_Done() when done != null:
return done(_that.error);case _:
  return null;

}
}

}

/// @nodoc


class SearchEvent_Hits extends SearchEvent {
  const SearchEvent_Hits( List<SearchHit> field0): _field0 = field0,super._();
  

 final  List<SearchHit> _field0;
 List<SearchHit> get field0 {
  if (_field0 is EqualUnmodifiableListView) return _field0;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_field0);
}


/// Create a copy of SearchEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SearchEvent_HitsCopyWith<SearchEvent_Hits> get copyWith => _$SearchEvent_HitsCopyWithImpl<SearchEvent_Hits>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SearchEvent_Hits&&const DeepCollectionEquality().equals(other._field0, _field0));
}


@override
int get hashCode => Object.hash(runtimeType,const DeepCollectionEquality().hash(_field0));

@override
String toString() {
  return 'SearchEvent.hits(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $SearchEvent_HitsCopyWith<$Res> implements $SearchEventCopyWith<$Res> {
  factory $SearchEvent_HitsCopyWith(SearchEvent_Hits value, $Res Function(SearchEvent_Hits) _then) = _$SearchEvent_HitsCopyWithImpl;
@useResult
$Res call({
 List<SearchHit> field0
});




}
/// @nodoc
class _$SearchEvent_HitsCopyWithImpl<$Res>
    implements $SearchEvent_HitsCopyWith<$Res> {
  _$SearchEvent_HitsCopyWithImpl(this._self, this._then);

  final SearchEvent_Hits _self;
  final $Res Function(SearchEvent_Hits) _then;

/// Create a copy of SearchEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(SearchEvent_Hits(
null == field0 ? _self._field0 : field0 // ignore: cast_nullable_to_non_nullable
as List<SearchHit>,
  ));
}


}

/// @nodoc


class SearchEvent_Done extends SearchEvent {
  const SearchEvent_Done({this.error}): super._();
  

 final  String? error;

/// Create a copy of SearchEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SearchEvent_DoneCopyWith<SearchEvent_Done> get copyWith => _$SearchEvent_DoneCopyWithImpl<SearchEvent_Done>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SearchEvent_Done&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'SearchEvent.done(error: $error)';
}


}

/// @nodoc
abstract mixin class $SearchEvent_DoneCopyWith<$Res> implements $SearchEventCopyWith<$Res> {
  factory $SearchEvent_DoneCopyWith(SearchEvent_Done value, $Res Function(SearchEvent_Done) _then) = _$SearchEvent_DoneCopyWithImpl;
@useResult
$Res call({
 String? error
});




}
/// @nodoc
class _$SearchEvent_DoneCopyWithImpl<$Res>
    implements $SearchEvent_DoneCopyWith<$Res> {
  _$SearchEvent_DoneCopyWithImpl(this._self, this._then);

  final SearchEvent_Done _self;
  final $Res Function(SearchEvent_Done) _then;

/// Create a copy of SearchEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = freezed,}) {
  return _then(SearchEvent_Done(
error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

/// @nodoc
mixin _$SearchPlace {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SearchPlace);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'SearchPlace()';
}


}

/// @nodoc
class $SearchPlaceCopyWith<$Res>  {
$SearchPlaceCopyWith(SearchPlace _, $Res Function(SearchPlace) __);
}


/// Adds pattern-matching-related methods to [SearchPlace].
extension SearchPlacePatterns on SearchPlace {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( SearchPlace_Shell value)?  shell,TResult Function( SearchPlace_Folder value)?  folder,TResult Function( SearchPlace_Home value)?  home,TResult Function( SearchPlace_Computer value)?  computer,required TResult orElse(),}){
final _that = this;
switch (_that) {
case SearchPlace_Shell() when shell != null:
return shell(_that);case SearchPlace_Folder() when folder != null:
return folder(_that);case SearchPlace_Home() when home != null:
return home(_that);case SearchPlace_Computer() when computer != null:
return computer(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( SearchPlace_Shell value)  shell,required TResult Function( SearchPlace_Folder value)  folder,required TResult Function( SearchPlace_Home value)  home,required TResult Function( SearchPlace_Computer value)  computer,}){
final _that = this;
switch (_that) {
case SearchPlace_Shell():
return shell(_that);case SearchPlace_Folder():
return folder(_that);case SearchPlace_Home():
return home(_that);case SearchPlace_Computer():
return computer(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( SearchPlace_Shell value)?  shell,TResult? Function( SearchPlace_Folder value)?  folder,TResult? Function( SearchPlace_Home value)?  home,TResult? Function( SearchPlace_Computer value)?  computer,}){
final _that = this;
switch (_that) {
case SearchPlace_Shell() when shell != null:
return shell(_that);case SearchPlace_Folder() when folder != null:
return folder(_that);case SearchPlace_Home() when home != null:
return home(_that);case SearchPlace_Computer() when computer != null:
return computer(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( int term,  String dir)?  shell,TResult Function( String dir)?  folder,TResult Function()?  home,TResult Function()?  computer,required TResult orElse(),}) {final _that = this;
switch (_that) {
case SearchPlace_Shell() when shell != null:
return shell(_that.term,_that.dir);case SearchPlace_Folder() when folder != null:
return folder(_that.dir);case SearchPlace_Home() when home != null:
return home();case SearchPlace_Computer() when computer != null:
return computer();case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( int term,  String dir)  shell,required TResult Function( String dir)  folder,required TResult Function()  home,required TResult Function()  computer,}) {final _that = this;
switch (_that) {
case SearchPlace_Shell():
return shell(_that.term,_that.dir);case SearchPlace_Folder():
return folder(_that.dir);case SearchPlace_Home():
return home();case SearchPlace_Computer():
return computer();}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( int term,  String dir)?  shell,TResult? Function( String dir)?  folder,TResult? Function()?  home,TResult? Function()?  computer,}) {final _that = this;
switch (_that) {
case SearchPlace_Shell() when shell != null:
return shell(_that.term,_that.dir);case SearchPlace_Folder() when folder != null:
return folder(_that.dir);case SearchPlace_Home() when home != null:
return home();case SearchPlace_Computer() when computer != null:
return computer();case _:
  return null;

}
}

}

/// @nodoc


class SearchPlace_Shell extends SearchPlace {
  const SearchPlace_Shell({required this.term, required this.dir}): super._();
  

 final  int term;
 final  String dir;

/// Create a copy of SearchPlace
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SearchPlace_ShellCopyWith<SearchPlace_Shell> get copyWith => _$SearchPlace_ShellCopyWithImpl<SearchPlace_Shell>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SearchPlace_Shell&&(identical(other.term, term) || other.term == term)&&(identical(other.dir, dir) || other.dir == dir));
}


@override
int get hashCode => Object.hash(runtimeType,term,dir);

@override
String toString() {
  return 'SearchPlace.shell(term: $term, dir: $dir)';
}


}

/// @nodoc
abstract mixin class $SearchPlace_ShellCopyWith<$Res> implements $SearchPlaceCopyWith<$Res> {
  factory $SearchPlace_ShellCopyWith(SearchPlace_Shell value, $Res Function(SearchPlace_Shell) _then) = _$SearchPlace_ShellCopyWithImpl;
@useResult
$Res call({
 int term, String dir
});




}
/// @nodoc
class _$SearchPlace_ShellCopyWithImpl<$Res>
    implements $SearchPlace_ShellCopyWith<$Res> {
  _$SearchPlace_ShellCopyWithImpl(this._self, this._then);

  final SearchPlace_Shell _self;
  final $Res Function(SearchPlace_Shell) _then;

/// Create a copy of SearchPlace
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? term = null,Object? dir = null,}) {
  return _then(SearchPlace_Shell(
term: null == term ? _self.term : term // ignore: cast_nullable_to_non_nullable
as int,dir: null == dir ? _self.dir : dir // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class SearchPlace_Folder extends SearchPlace {
  const SearchPlace_Folder({required this.dir}): super._();
  

 final  String dir;

/// Create a copy of SearchPlace
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SearchPlace_FolderCopyWith<SearchPlace_Folder> get copyWith => _$SearchPlace_FolderCopyWithImpl<SearchPlace_Folder>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SearchPlace_Folder&&(identical(other.dir, dir) || other.dir == dir));
}


@override
int get hashCode => Object.hash(runtimeType,dir);

@override
String toString() {
  return 'SearchPlace.folder(dir: $dir)';
}


}

/// @nodoc
abstract mixin class $SearchPlace_FolderCopyWith<$Res> implements $SearchPlaceCopyWith<$Res> {
  factory $SearchPlace_FolderCopyWith(SearchPlace_Folder value, $Res Function(SearchPlace_Folder) _then) = _$SearchPlace_FolderCopyWithImpl;
@useResult
$Res call({
 String dir
});




}
/// @nodoc
class _$SearchPlace_FolderCopyWithImpl<$Res>
    implements $SearchPlace_FolderCopyWith<$Res> {
  _$SearchPlace_FolderCopyWithImpl(this._self, this._then);

  final SearchPlace_Folder _self;
  final $Res Function(SearchPlace_Folder) _then;

/// Create a copy of SearchPlace
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? dir = null,}) {
  return _then(SearchPlace_Folder(
dir: null == dir ? _self.dir : dir // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class SearchPlace_Home extends SearchPlace {
  const SearchPlace_Home(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SearchPlace_Home);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'SearchPlace.home()';
}


}




/// @nodoc


class SearchPlace_Computer extends SearchPlace {
  const SearchPlace_Computer(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SearchPlace_Computer);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'SearchPlace.computer()';
}


}




// dart format on
